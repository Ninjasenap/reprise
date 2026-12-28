# Independent column splits in configuration proposals

The `zones` and `saveTemplate` operations accept either `rows` or `heights`. Supplying both or neither rejects the whole proposal. Proposals that use `rows` behave as before, and the format remains version 1.

```json
{"op":"zones","id":"<id>","name":"Studio","widths":"26/37/37","heights":"100|60/40|25/25/50","display":"current"}
```

## Syntax

- `|` separates columns from left to right. The number of columns must match `widths`.
- `/` separates heights within a column from top to bottom. `100` is an undivided column.
- Heights are canonical ASCII integers. Each column must sum to 100.
- Spaces, commas, signs, percent signs, leading zeros and empty parts are rejected.
- `ZoneTemplate` enforces the limits on cell size and cells per column.

The ratio shorthand in `layout` always creates one row and does not accept heights.

## Discovery

`operations[].alternatives` maps `rows` to `heights`. The field itself is described in `alternativeSettings`. The existing `settings`, `required` and `optional` entries keep their version 1 content, so `rows` is still listed as required unless its alternative is present.

## Review

The parsed heights must equal the heights stored in the template, otherwise the proposal is rejected. The local review lists exact heights before and after for each changed grid that equal rows cannot describe. This includes undo and removal. The display preview does the same and passes the complete template to the diagram.

Snapshots do not reveal whether an existing grid has independent splits. A proposal that replaces such a grid shows the previous heights in the local review.
