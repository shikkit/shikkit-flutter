# b2c_commerce_starter

Copy-paste template for a B2C shopping assistant. It is a workspace example, not a package you depend on (`publish_to: none`). Copy the pieces you need into your app and wire them to your store.

`agent_kit_commerce` 0.2.0 was the last published release of this preset. It stays on pub for existing apps. New apps start from this template.

## Copy into your app

1. Copy `lib/` into your app (or a folder your app imports).
2. Point the imports at your package, or keep them as `package:b2c_commerce_starter/...` only if you vendor this folder as that package.
3. Add the kit packages your copy calls:

```yaml
dependencies:
  shikkit_core: ^1.15.0
  shikkit_ui: ^0.12.0
  flutter:
    sdk: flutter
```

4. Build an `EcommercePreset` with a `StoreMapping` of your catalog, cart, and checkout functions, then register `preset.tools` and `preset.actions` on the conversation and chat widget. `preset.systemPrompt` is the shopping system text. Pass `currentState: preset.currentState` to the conversation as well: the assistant then knows the current cart when each reply starts, including a change made outside the chat. When `updateCartLine` is connected, the cart card has plus and minus buttons under each line. They need a `Material` ancestor, such as `MaterialApp` gives.

`test/fixtures/fake_store.dart` is an in-memory store for tests. `tool/eval/shopping_eval.dart` is an optional live-model eval, not part of `flutter test`:

```bash
dart run tool/eval/shopping_eval.dart --base-url <url> --model <model>
```

The API key is read from `--api-key` or `SHOPPING_EVAL_API_KEY` and is not printed.

## Core primitives this template uses

Safety and checkout no longer live in the template. They come from `package:shikkit_core/shikkit_core.dart`:

- `UntrustedText` and `InjectionScreen` sanitize store text before it reaches the model.
- `OpaqueRefRegistry<Product>` (prefix `p`) turns search hits into handles like `p1`. A later page does not invalidate an earlier one. Raw product ids are not sent to the model. `add_to_cart` resolves the handle and rejects an unknown one before it calls the store.
- A second `OpaqueRefRegistry<CartLine>` (prefix `c`) is synced on each cart read. Cart tools take those handles (`c1`, `c2`).
- `TwoPhaseCommitStore<CheckoutInputs, OrderDraft>` prepares and submits checkout. `buildFingerprint` is the snapshot fingerprint; `canonicalFingerprintHash` is what the ledger stores. Pass a `CommitLedger` (`MemoryCommitLedger` by default) when you need the same idempotency protection across restarts.

## Migrating from agent_kit_commerce 0.2.0

Stop depending on `agent_kit_commerce` and copy this template instead. Expect these replacements:

| 0.2.0 | This template |
|---|---|
| `UntrustedText`, `InjectionScreen` | import them from `shikkit_core` |
| `SeenProducts` | `OpaqueRefRegistry<Product>` (`p1`, `p2`, …) and `OpaqueRefRegistry<CartLine>` (`c1`, `c2`, …) |
| `DraftStore`, `CheckoutLedger`, `InMemoryCheckoutLedger` | `TwoPhaseCommitStore` and `CommitLedger` / `MemoryCommitLedger` |
| Model-visible product and cart line ids | opaque refs; the host still receives real ids inside `StoreMapping` |

`EcommercePreset`, `CommerceConfig`, `StoreMapping`, the seven shopping tools, the cards, and the strings are still here. Checkout tool statuses are unchanged: `cart_empty`, `needs_details`, `stale`, `already_placed`, `unknown_outcome`, `draft_not_found`.
