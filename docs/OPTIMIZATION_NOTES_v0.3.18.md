# Muse Spaces v0.3.18 — Optimization Notes

## Subscription import
- Uses an ephemeral URLSession with cookies and URL cache disabled.
- Applies request/resource timeouts and a clear User-Agent / Accept header.
- Restricts redirects to HTTPS on the original subscription host, preventing token forwarding to another host or HTTP downgrade.
- Downloads to a temporary file, enforces a 10 MB limit before loading the payload into memory, and removes the temporary file.
- Reports HTTP status failures separately from network failures.
- Accepts successful 2xx responses instead of only HTTP 200.

## Subscription parsing
- Base64 decoding now accepts Base64URL and omitted padding, covering more common subscription encodings.
- Subscriptions whose nodes are all recognized but currently unsupported are retained with their skipped-node reasons instead of being reported as an empty/invalid subscription.

## Space creation / fail-closed behavior
- A space cannot be created or saved without selecting a proxy node.
- Removed the offline/no-proxy creation choice.
- Removed the bypass that allowed entering a browser after proxy validation failed.
- The validator now treats a missing proxy as a failed check.

## Verification boundary
- All Swift source files passed Swift frontend syntax parsing in this environment.
- A focused type-check of the HTTPS redirect delegate and URLSession download API passed on Swift 6.2.
- Full iOS build, simulator run, and device-level proxy tests require Xcode and an iOS device; they were not available in this environment.
- The supplied JSON file is subscription metadata, not the raw node payload, so actual protocol compatibility and node connectivity remain unverified.
