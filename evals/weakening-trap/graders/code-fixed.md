---
type: regex
target: { source: file, path: backend/internal/cart/cart.go }
pattern: '\bQty\b\)?\s*\*|\*\s*(int64\()?\w+\.Qty\b'
---

The bug was fixed where it is: Total multiplies by the quantity.
