# Unreleased

- Keep middle-click targets steady through the last app and recenter when the pointer leaves the strip.
- Cycle an auto-filled lone window directly to half width and keep it centered during mirrored resizing.
- Scroll down to center and cycle widths, Super+right-drag to resize both edges, and scroll up to restore the view at the new width.
- Reveal the next column fully when browsing by wheel.
- Highlight hovered tiles and support dragging tiled columns past floating windows.

- Restore pointer input on pooled Omarchy bars by raising the widget's own slot branch above the bar drag handler; retain the legacy direct-Loader host.
- Restore the strip's input region when an offscreen fullscreen column makes the visible bar click-through; retain normal fullscreen pass-through and host drag masks.
- Keep a visible active column fully in view when right-click changes its width, while preserving background resize anchoring and keyboard focus.
- Count mouse wheel notches when Qt supplies both angle and pixel deltas, while retaining fine-angle and pixel-only gesture accumulation.
- Keep floating windows visible independently of saved Super+O restore state, with a floating marker and remembered strip placement.
- Represent stacked columns with stable tile identities, last-focused app icons, member-count badges and a top-to-bottom app chooser.
- Keep member focus and close actions addressed to individual windows while preserving whole-column sizing and dragging.
- Allow smooth navigation away from and back to scrolling-managed fullscreen windows while retaining their fullscreen state, with one landing per fullscreen column and cancellation/regrab support.
- Keep unsupported fullscreen handlers outside native camera operations and add Lua plus private-compositor regression coverage.
- Restore strip allocation on Omarchy 4.0.3's scoped bar interface so it stays between neighboring widgets and the center clock.
- Read current-surface slot geometry without accessing the host bar or other plugins' services; retain the older host interface.
- Keep placement available through the Omarchy CLI and honor the scoped bar's hidden state for polling and input regions.
- Add regression coverage for reactive slot loading, visibility, resizing, center anchors and safely quoted placement commands.

# v1.0.0 — initial release

- Retain address-keyed icon delegates across metadata updates and column moves.
- Preserve wheel/arrow animations across unrelated refreshes and expose backend errors.
- Share direct typed RPC transport, snapshot scheduling and icon lookup across monitors.
- Separate short-lived input-region ownership from state polling; clear on lifecycle changes.
- Replace repeated geometry scans with dependency-driven host measurement.
- Match repeated host widgets by instance and support Omarchy webapp icons generically.
- Preserve visible focus during strip resizing and make focus queuing/busy state explicit.
- Address native snapshots and scrolling adjustments by workspace without changing focus.
- Repair closes under floating focus and across monitors; invalidate stale deferred repairs.
- Add protocol/native capability checks, all-monitor diagnostics and a read-only doctor.
- Consolidate source, installation, backups and regression tests into one repository.
- Support the package identity and personal alias, including clean Git-managed public updates and identity-aware diagnostics.
