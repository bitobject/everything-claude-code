// Package archtest checks the rules go-arch-lint can't see, in the style of the Go project's
// own go/build deps test. go-arch-lint checks imports between components; these check what is
// inside them:
//   - entity and usecase declare no struct tags: no JSON, DB or validation concerns inside;
//   - entity.Restore* is called only by repository adapters (it skips the creation rules);
//   - only test files import test support (pgtest, apitest, usecasetest, telemetrytest), cmd/
//     included, which go-arch-lint lets import any package of the module;
//   - a module's SQL names no other module's schema, nor River's (sqlc sees every schema);
//   - a module's migrations work only in its own schema, with schema-qualified names.
//
// The standard library imports allowed in entity and usecase are checked by depguard
// (.golangci.yml), because go-arch-lint always allows the standard library.
package archtest

import (
	"bufio"
	"go/ast"
	"go/parser"
	"go/token"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"testing"
)

const (
	internalDir   = ".."
	moduleDir     = "../.."            // backend/: go.mod, cmd/, internal/, migrations/
	migrationsDir = "../../migrations" // goose files of every module
)

// goFiles returns the non-test Go files under dir, skipping the directories the go command
// ignores (testdata, vendor, names starting with . or _).
func goFiles(t *testing.T, dir string) []string {
	t.Helper()
	var files []string
	err := filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if name := d.Name(); d.IsDir() && path != dir &&
			(name == "testdata" || name == "vendor" || strings.HasPrefix(name, ".") || strings.HasPrefix(name, "_")) {
			return filepath.SkipDir
		}
		if !d.IsDir() && strings.HasSuffix(path, ".go") && !strings.HasSuffix(path, "_test.go") {
			files = append(files, path)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return files
}

func parse(t *testing.T, path string) *ast.File {
	t.Helper()
	f, err := parser.ParseFile(token.NewFileSet(), path, nil, parser.SkipObjectResolution)
	if err != nil {
		t.Fatal(err)
	}
	return f
}

// modules returns the business modules: directories under internal/ other than the shared ones.
func modules(t *testing.T) []string {
	t.Helper()
	entries, err := os.ReadDir(internalDir)
	if err != nil {
		t.Fatal(err)
	}
	shared := map[string]bool{"api": true, "archtest": true, "gen": true, "kernel": true, "platform": true}
	var mods []string
	for _, e := range entries {
		if e.IsDir() && !shared[e.Name()] {
			mods = append(mods, e.Name())
		}
	}
	return mods
}

func TestInnerLayersHaveNoStructTags(t *testing.T) {
	for _, mod := range modules(t) {
		for _, layer := range []string{"entity", "usecase"} {
			dir := filepath.Join(internalDir, mod, layer)
			if _, err := os.Stat(dir); err != nil {
				continue // a thin module has no layers
			}
			for _, path := range goFiles(t, dir) {
				if strings.Contains(path, "test"+string(filepath.Separator)) {
					continue // test helpers (usecasetest)
				}
				ast.Inspect(parse(t, path), func(n ast.Node) bool {
					if f, ok := n.(*ast.Field); ok && f.Tag != nil {
						t.Errorf("%s: struct tag %s: inner layers carry no json/db tags; map in an adapter", path, f.Tag.Value)
					}
					return true
				})
			}
		}
	}
}

func TestRestoreIsCalledOnlyByRepositories(t *testing.T) {
	for _, path := range goFiles(t, internalDir) {
		if strings.Contains(path, string(filepath.Separator)+"repository"+string(filepath.Separator)) {
			continue
		}
		f := parse(t, path)
		entityNames := map[string]bool{}
		for _, imp := range f.Imports {
			if p := strings.Trim(imp.Path.Value, `"`); strings.HasSuffix(p, "/entity") {
				name := "entity"
				if imp.Name != nil {
					name = imp.Name.Name
				}
				entityNames[name] = true
			}
		}
		ast.Inspect(f, func(n ast.Node) bool {
			sel, ok := n.(*ast.SelectorExpr)
			if !ok {
				return true
			}
			if x, ok := sel.X.(*ast.Ident); ok && entityNames[x.Name] && strings.HasPrefix(sel.Sel.Name, "Restore") {
				t.Errorf("%s: %s.%s outside a repository adapter: create aggregates with New*, rebuild them only in repository/", path, x.Name, sel.Sel.Name)
			}
			return true
		})
	}
}

// modulePath returns the module path declared in go.mod.
func modulePath(t *testing.T) string {
	t.Helper()
	f, err := os.Open(filepath.Join(moduleDir, "go.mod"))
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = f.Close() }() // read-only
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		if rest, ok := strings.CutPrefix(strings.TrimSpace(sc.Text()), "module "); ok {
			return strings.Trim(strings.TrimSpace(rest), `"`)
		}
	}
	t.Fatalf("no module line in %s/go.mod (%v)", moduleDir, sc.Err())
	return ""
}

// isTestSupport reports whether a path inside the module is test support: a path element ends
// in "test" (pgtest, apitest, usecasetest, telemetrytest), as in the standard library's
// httptest. Don't give production packages such names.
func isTestSupport(rel string) bool {
	for elem := range strings.SplitSeq(filepath.ToSlash(rel), "/") {
		if strings.HasSuffix(elem, "test") {
			return true
		}
	}
	return false
}

// TestOnlyTestsImportTestSupport: fakes, test databases and contract checks never reach a
// binary. go-arch-lint can't see this for cmd/, whose component may import any package of the
// module (anyProjectDeps), nor for a new package that no component covers yet.
func TestOnlyTestsImportTestSupport(t *testing.T) {
	prefix := modulePath(t) + "/"
	for _, path := range goFiles(t, moduleDir) {
		dir, err := filepath.Rel(moduleDir, filepath.Dir(path))
		if err != nil {
			t.Fatal(err)
		}
		if isTestSupport(dir) {
			continue // test support may build on test support
		}
		for _, imp := range parse(t, path).Imports {
			p, err := strconv.Unquote(imp.Path.Value)
			if err != nil {
				t.Fatalf("%s: import %s: %v", path, imp.Path.Value, err)
			}
			if rel, ok := strings.CutPrefix(p, prefix); ok && isTestSupport(rel) {
				t.Errorf("%s imports %s, which is test support: only _test.go files may import it", path, p)
			}
		}
	}
}

// qualified matches schema-qualified names: leads.leads, billing.charges, river.river_job.
var qualified = regexp.MustCompile(`(?i)\b([a-z_][a-z0-9_]*)\.([a-z_][a-z0-9_]*)\b`)

func TestQueriesStayInTheirModuleSchema(t *testing.T) {
	mods := modules(t)
	foreign := map[string]bool{"river": true}
	for _, m := range mods {
		foreign[m] = true
	}
	for _, mod := range mods {
		err := filepath.WalkDir(filepath.Join(internalDir, mod), func(path string, d fs.DirEntry, err error) error {
			if err != nil || d.IsDir() || filepath.Ext(path) != ".sql" {
				return err
			}
			b, err := os.ReadFile(path)
			if err != nil {
				return err
			}
			for i, line := range strings.Split(string(b), "\n") {
				line, _, _ = strings.Cut(line, "--") // comments may name anything
				for _, m := range qualified.FindAllStringSubmatch(line, -1) {
					if schema := strings.ToLower(m[1]); foreign[schema] && schema != mod {
						t.Errorf("%s:%d: %s reads or writes schema %q: a module uses only its own schema; call the other module's contract", path, i+1, mod, schema)
					}
				}
			}
			return nil
		})
		if err != nil {
			t.Fatal(err)
		}
	}
}

const (
	sqlIdent  = `[a-z_][a-z0-9_$]*`
	sqlName   = sqlIdent + `(?:\.` + sqlIdent + `)?`
	sqlNames  = sqlName + `(?:\s*,\s*` + sqlName + `)*`
	sqlIdents = sqlIdent + `(?:\s*,\s*` + sqlIdent + `)*`
)

var (
	// migrationFile is a goose migration: <version>_<name>.sql.
	migrationFile = regexp.MustCompile(`^\d+_([a-z0-9_]+)\.sql$`)
	// ddlNames: the objects a CREATE, ALTER or DROP of a table, view, sequence, type, domain,
	// function or procedure names, and an ALTER or DROP INDEX (group 1 marks a temporary table,
	// which has no schema).
	ddlNames = regexp.MustCompile(`(?i)\b(?:(?:CREATE(?:\s+OR\s+REPLACE)?|ALTER|DROP)\s+(?:(?:GLOBAL|LOCAL)\s+)?((?:TEMP|TEMPORARY)\s+)?` +
		`(?:UNLOGGED\s+)?(?:RECURSIVE\s+)?(?:MATERIALIZED\s+)?(?:TABLE|VIEW|SEQUENCE|TYPE|DOMAIN|FUNCTION|PROCEDURE)|(?:ALTER|DROP)\s+INDEX(?:\s+CONCURRENTLY)?)` +
		`\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?(?:ONLY\s+)?(` + sqlNames + `)`)
	// createIndexOn: the table of a CREATE INDEX. The index lives in its table's schema, and
	// PostgreSQL takes no schema on the index name.
	createIndexOn = regexp.MustCompile(`(?i)\bCREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:CONCURRENTLY\s+)?(?:(?:IF\s+NOT\s+EXISTS\s+)?` + sqlIdent + `\s+)?ON\s+(?:ONLY\s+)?(` + sqlName + `)`)
	// schemaNames: CREATE, ALTER and DROP SCHEMA, GRANT or COMMENT ON SCHEMA, IN SCHEMA, SET SCHEMA.
	schemaNames = regexp.MustCompile(`(?i)\b(?:CREATE|ALTER|DROP|ON|IN|SET)\s+SCHEMA\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?(` + sqlIdents + `)`)
)

// moduleOf returns the module a migration's name starts with (<module>[_<what>]), or "".
func moduleOf(name string, mods []string) string {
	found := ""
	for _, m := range mods {
		if (name == m || strings.HasPrefix(name, m+"_")) && len(m) > len(found) {
			found = m
		}
	}
	return found
}

// sqlCode returns the SQL in path without comments and string literals, which may name
// anything, and without the quotes of quoted identifiers. Line breaks stay where they were.
func sqlCode(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	src := string(b)
	var out strings.Builder
	// upTo returns the length of rest up to and including end, or all of rest.
	upTo := func(rest, end string, from int) int {
		if i := strings.Index(rest[from:], end); i >= 0 {
			return from + i + len(end)
		}
		return len(rest)
	}
	for i := 0; i < len(src); {
		rest, n := src[i:], 1
		switch {
		case strings.HasPrefix(rest, "--"):
			if n = strings.IndexByte(rest, '\n'); n < 0 { // the line break stays
				n = len(rest)
			}
		case strings.HasPrefix(rest, "/*"):
			n = upTo(rest, "*/", 2)
		case rest[0] == '\'':
			for n = upTo(rest, "'", 1); strings.HasPrefix(rest[n:], "'"); { // '' is a quote inside
				n = upTo(rest, "'", n+1)
			}
			out.WriteString("''")
		case rest[0] == '"':
		default:
			out.WriteByte(rest[0])
		}
		if n > 1 {
			out.WriteString(strings.Repeat("\n", strings.Count(rest[1:n], "\n")))
		}
		i += n
	}
	return out.String()
}

// TestModuleMigrationsStayInTheirSchema: a module's migration (<version>_<module>[_<what>].sql,
// <module> a directory under internal/) names no schema but its own (the module's name): not
// another module's, not River's. The tables, indexes, views, sequences, types, functions and
// procedures it creates, changes and drops are in that schema, always schema-qualified: an
// unqualified name lands in public, outside every module. It reads the SQL as text, so names
// built at run time (EXECUTE format(...)) or reached through search_path aren't seen.
//
// The other files are no module's, and they may not name a module's schema (a module migration
// named without its module would otherwise escape). River's migrations (<version>_river_<NNN>.sql) are checked by
// migrations/river_test.go, which compares them with River's own SQL; the rest
// (00001_privileges.sql, 00003_river_schema.sql, 00011_river_maintain.sql) only by squawk and by
// the PostgreSQL tests, which run every migration and then work as the application role.
func TestModuleMigrationsStayInTheirSchema(t *testing.T) {
	mods := modules(t)
	foreign := map[string]bool{"river": true}
	for _, m := range mods {
		foreign[m] = true
	}
	entries, err := os.ReadDir(migrationsDir)
	if err != nil {
		t.Fatal(err)
	}
	checked := 0
	for _, e := range entries {
		m := migrationFile.FindStringSubmatch(e.Name())
		if m == nil {
			continue
		}
		path := filepath.Join(migrationsDir, e.Name())
		code := sqlCode(t, path)
		line := func(offset int) int { return 1 + strings.Count(code[:offset], "\n") }
		mod := moduleOf(m[1], mods)
		if mod == "" {
			// A file that is no module's doesn't work in a module's schema either; otherwise a
			// migration named without its module would escape the rules below.
			misnamed := func(offset int, schema string) {
				if schema = strings.ToLower(strings.TrimSpace(schema)); slices.Contains(mods, schema) {
					t.Errorf("%s:%d: names schema %q but isn't named after that module: call it <version>_%s_<what>.sql so the module's rules apply", path, line(offset), schema, schema)
				}
			}
			for _, loc := range qualified.FindAllStringSubmatchIndex(code, -1) {
				misnamed(loc[0], code[loc[2]:loc[3]])
			}
			for _, loc := range schemaNames.FindAllStringSubmatchIndex(code, -1) {
				for name := range strings.SplitSeq(code[loc[2]:loc[3]], ",") {
					misnamed(loc[0], name)
				}
			}
			continue
		}
		checked++

		for _, loc := range qualified.FindAllStringSubmatchIndex(code, -1) {
			if schema := strings.ToLower(code[loc[2]:loc[3]]); foreign[schema] && schema != mod {
				t.Errorf("%s:%d: a migration of %s names schema %q: a module's migrations work only in its own schema", path, line(loc[0]), mod, schema)
			}
		}
		for _, loc := range schemaNames.FindAllStringSubmatchIndex(code, -1) {
			for name := range strings.SplitSeq(code[loc[2]:loc[3]], ",") {
				if schema := strings.ToLower(strings.TrimSpace(name)); schema != mod {
					t.Errorf("%s:%d: a migration of %s names schema %q: a module's migrations work only in its own schema", path, line(loc[0]), mod, schema)
				}
			}
		}
		object := func(offset int, name string) {
			name = strings.ToLower(strings.TrimSpace(name))
			schema, _, ok := strings.Cut(name, ".")
			switch {
			case !ok:
				t.Errorf("%s:%d: unqualified name %s: PostgreSQL resolves it in public, outside every module; write %s.%s", path, line(offset), name, mod, name)
			case foreign[schema]:
				// reported above as another module's schema
			case schema != mod:
				t.Errorf("%s:%d: %s is outside schema %s: a module's migrations create and change objects only in its own schema", path, line(offset), name, mod)
			}
		}
		for _, loc := range ddlNames.FindAllStringSubmatchIndex(code, -1) {
			if loc[2] >= 0 {
				continue // a temporary table: no schema
			}
			for name := range strings.SplitSeq(code[loc[4]:loc[5]], ",") {
				object(loc[0], name)
			}
		}
		for _, loc := range createIndexOn.FindAllStringSubmatchIndex(code, -1) {
			object(loc[0], code[loc[2]:loc[3]])
		}
	}
	if checked == 0 && len(mods) > 0 {
		t.Errorf("%s: no migration named <version>_<module>[_<what>].sql for the modules %v", migrationsDir, mods)
	}
}
