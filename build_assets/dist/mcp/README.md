# Witty MCP Registry Packaging

Witty publishes its local stdio MCP server (`io.github.witty-terminal/witty-mcp`) to the official MCP Registry (`https://registry.modelcontextprotocol.io`) using `.mcpb` bundles attached to GitHub Releases.

## Why `.mcpb` over OCI

- Zero Docker requirement on end-user machines and zero extra container registry credentials in CI.
- Direct access to local UID-owned headless Witty sessions over the host runtime socket (`$XDG_RUNTIME_DIR/witty/`).
- Reuses existing GitHub Releases, `SHA256SUMS`, Cosign keyless signatures, and SLSA provenance attestations.
- Preserves macOS code signatures and frameworks by shipping `Witty.app` intact with symlinks (`zip -ryq`).

An OCI image (`ghcr.io/witty-terminal/witty-mcp:<version>`) can be added as an additional entry in `packages[]` later if containerized headless CI demand appears.

## Files

- `../../server.json`: Root metadata manifest (`2025-12-11` schema) with no placeholder hashes. Keep `version` aligned with `VERSION` and `v.mod`.
- `manifest.json.in`: MCP Bundle `0.3` manifest template rendered into each `.mcpb` archive.
- `server.json.in`: Release `server.json` template populated with real `fileSha256` digests and download URLs.
- `generate_mcp_bundles.vsh`: Pure V generator run by `.github/workflows/release.yml` to build per-platform `.mcpb` bundles and render `dist/server.json`.

## Local Dry Run

```sh
v run build_assets/dist/mcp/generate_mcp_bundles.vsh \
  --version 0.0.16 \
  --tag 0.0.16 \
  --dist-dir /path/to/release-archives \
  --out-dir /tmp/witty-mcp-out
mcp-publisher validate /tmp/witty-mcp-out/server.json --offline
```

## Automated Release Flow (`0.0.16+`)

1. `release.yml` builds `witty-mcp-*.mcpb` and `server.json` from the verified release archives.
2. `.mcpb` bundles are appended to `SHA256SUMS`, signed with Cosign, attested with SLSA provenance, and uploaded to the GitHub Release alongside `server.json`.
3. The `publish-mcp-registry` job runs after the release is live, downloads `server.json`, validates it with `mcp-publisher`, authenticates via `mcp-publisher login github-oidc`, and publishes to `registry.modelcontextprotocol.io`.

`0.0.15` reports `serverInfo.version = "0.1.0"`. Starting with `0.0.16`, `agent/mcp.v` reports `build_meta.version_string`.
