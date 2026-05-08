# Wishlist

The wishlist is the lightweight backlog and checkpoint surface for future work.

## What Lives Here

- `WishlistView.swift`
  The SwiftUI surface for viewing, adding, toggling, and deleting wishlist items.

## Current Storage

Today the wishlist persists to `data/wishlist.json` relative to the current working directory.

That is convenient for development checkpoints in this repo, but it is also an architectural smell because it depends on launch context.

## Intended Use

- capture future ideas quickly
- rewrite rough notes into actionable next-session items
- separate built-in product directions from user-entered notes

## Next Improvements

- move storage behind `DataDirectory`
- add ordering, priority, or sections for "now / next / later"
- support richer note text than one-line items
