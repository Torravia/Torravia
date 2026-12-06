# Community search providers

Torravia bundles and enables Academic Torrents only. Additional implementations
and the published catalog live in [Torravia-Providers](https://github.com/Torravia/Torravia-Providers),
a separate repository accepting community pull requests.

## Use providers

Open **Settings → Search**. The app reads the community catalog at startup and
refreshes it every six hours while running. **Refresh** checks it immediately.
If GitHub’s raw-file endpoint has a transport failure, the app retries through
GitHub’s contents API for the same file and branch.
New entries appear alongside Academic Torrents, disabled, with their description,
homepage, status, and the existing enable switch. There are no file or URL import controls.

Turn on a switch to review the provider's author/version and approve running its
code. Torravia retrieves that catalog entry's published implementation and verifies
its SHA-256 hash and metadata before enabling it. Discovery and activation do not
execute the script. Searches and availability checks execute enabled providers only.
Python 3 is required for community providers; use `brew install python` if needed.
The runtime locates Python in standard Homebrew locations or its process PATH and
does not install packages. Providers use the standard library.

Disable a provider with its switch. **Select All** asks for approval for any new
community implementations. **Restore Defaults** selects Academic Torrents only.
At least one provider remains enabled.

A changed implementation is disabled until you approve its current version by
turning its switch on again. Removed catalog entries disappear from Settings; if
your last source disappears, Academic Torrents is enabled. Network errors or invalid
catalog responses retain the last valid cached catalog and approved code. Startup
loads this cache before contacting the repository. The cache and approval records
live under Application Support/TorraviaPublic/SearchProviders.

Community scripts execute Python code on your Mac, with effective macOS permissions.
A separate process is not a security sandbox. Their networking does not automatically
inherit Torravia's proxy settings. The hash pins the approved code; it does not prove
that community code is trustworthy. Python receives literal arguments without a
shell, isolated import paths/environment, closed stdin, bounded output and a timeout.

## Contribute

Submit provider implementations, tests, licenses, and catalog entries to
[Torravia-Providers](https://github.com/Torravia/Torravia-Providers), following
its [provider interface](https://github.com/Torravia/Torravia-Providers/blob/main/docs/provider-interface.md).
Its CI validates catalog metadata and script hashes without executing submissions.
Publication requires a maintainer merge, after which client discovery needs no app rebuild.
The catalog initially contains no community providers. Academic Torrents remains
maintained in this client repository and is not duplicated into the catalog.

Contribute client UI, catalog synchronization, execution-interface improvements, and
Academic Torrents fixes here. Do not add other provider implementations to client
sources or release artifacts. Torravia interface v1 is not qBittorrent-compatible.
