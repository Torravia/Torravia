# Contributing

Build and test using README.md. Describe the problem, user-visible behavior, and
validation in a pull request. Keep native libraries, matching headers, and their
licenses together. Dependency updates must pass the native compatibility suite.

Use generated test data and public research examples. Never commit real download
queues, credentials, access tokens, signing keys, or screenshots of personal data.
Academic Torrents is the only bundled search provider. Keep additional providers
in the separate [Torravia-Providers](https://github.com/Torravia/Torravia-Providers) repository; do not submit them for inclusion in the
client or its release artifacts. See [the provider development guide](docs/search-providers.md)
for building, testing, and distributing external providers. Contributions to the
provider interface, catalog synchronization, settings UI, and bundled Academic Torrents provider are welcome.
Generic torrent and magnet support remains supported.
