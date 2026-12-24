This example is the former `agent_kit_commerce` package. `agent_kit_commerce` 0.2.0 is the final published release and stays on pub.dev; the package is retired from the workspace. It is relocated here as a copy-paste template on `shikkit_core` 1.3.0 primitives. One intentional behavior change: product references in model context are now opaque `p1`-style refs via `OpaqueRefRegistry`.

## 0.3.0

- `submit_order` now declares the outcome of what it returns, through `AgentTool.outcomeOf` (needs `shikkit_core` 1.12.0). A placed order is `succeeded`, a notice of an unknown outcome is `unknown`, and every other notice is `failed`, so the assistant is no longer told that a rejected or stale order went through. Nothing else in the tools changed.

## 0.2.0

- `CommerceStrings.orderConfirmation` (en/ar) and preset wording for `submit_order`: a plain sentence on the confirmation card, overridable through `CommerceLocalizations.withOverrides`.

## 0.1.0

- Shopping tools for search, cart, and checkout: `search_products`, `get_cart`, `add_to_cart`, `update_cart_line`, `remove_cart_line`, `prepare_order`, and `submit_order`.
- Tuned assistant prompt. A fixed shopping block comes first; store name and extra guidance are appended after it.
- Confirmation gate on `submit_order`. The order summary uses the `confirmationDetail` seam from `shikkit_ui` 0.1.0 (`shikkit_ui: ^0.1.0`).
- Duplicate-order protection: a checkout key, in-flight dedupe, a `CheckoutLedger` (memory by default, durable when the host supplies one), and unknown-outcome handling with optional `lookupOrder`.
- Untrusted-text defenses: sanitizing, an injection screen, and a seen-product guard on cart changes.
- Ready-made chat cards for search results, the cart, order confirmation, and a placed order.
- Localization for English and Arabic, including right-to-left layout.

If a backend ignores the idempotency key, a retry after an unknown outcome can create a second order. The preset still sends the same key for every attempt of one draft, joins concurrent submits into one host call, and does not call `submitOrder` again after it has recorded that draft as placed.
