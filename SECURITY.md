# Security policy

This community derivative is maintained separately from ApodexAI/FrontierAgent.

## Report privately

Please use [GitHub private vulnerability reporting](https://github.com/chenyuqing/FrontierAgent/security/advisories/new).
Do not post API keys, device identifiers, conversations, signing files or exploitable vulnerability details in public issues.
If private reporting is unavailable, open an issue requesting a private contact channel without disclosing the vulnerability.

Include the affected platform/version, reproduction steps using synthetic data, impact and a proposed fix if available.
This is a community project; no guaranteed response time is currently offered.
Issues affecting the original framework can also be reported according to the
[upstream security policy](https://github.com/ApodexAI/FrontierAgent/security/policy).

## Scope and current development versions

- Android 0.5.x: model credentials, local files, WebView, provider requests and embedded CLI.
- iOS 0.2.x: Keychain, local files, WKWebView, CLI interpreter and loopback relay.
- Desktop: tool permissions, sandbox boundaries, provider configuration and native bridges.

The mobile apps send prompts and selected source material to the user's chosen model provider.
Keys stay in the platform secure store; users control which provider receives their requests.
Generated reports may contain imported material: review a report before sharing it.

The public repository excludes personal `.env` files, app containers, signing material, session data,
build caches and developer-signed packages. Revoke any credential accidentally disclosed in a log or issue.
