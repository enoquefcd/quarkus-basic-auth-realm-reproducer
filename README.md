# Quarkus Basic auth challenge missing `realm` — reproducer

Minimal, deterministic reproducer for the following Quarkus behaviour:

When `quarkus.http.auth.basic=true` is set and `quarkus.http.auth.realm` is left unset (the default),
the `WWW-Authenticate` challenge on a 401 is the bare string `basic` — no `realm` parameter.

[RFC 7617 §2](https://www.rfc-editor.org/rfc/rfc7617#section-2) requires `realm` for Basic challenges:

> The authentication parameter 'realm' is REQUIRED ([RFC7235], Section 2.2).
> The authentication parameter 'charset' is OPTIONAL (see Section 2.1).

A bare `Basic` / `basic` challenge therefore does not satisfy the scheme-specific requirements for Basic.

Modern HTTP clients (Apache HttpClient 4.5+, browsers, etc.) tolerate the missing `realm`. Stricter
or older clients reject the challenge and never send `Authorization` on the retry, surfacing the 401
to the caller despite valid credentials being available. This repo demonstrates that with
Apache HttpClient `4.1.1` (released 2011).

## What's in here

```
.
├── src/                         # Quarkus 3.32.4 server (single GET /hello, Basic auth)
│   └── main/
│       ├── java/org/acme/HelloResource.java
│       └── resources/application.properties
├── legacy-client/               # Standalone Maven module with HttpClient 4.1.1
│   └── src/main/java/org/acme/LegacyClient.java
├── scripts/
│   ├── assert-no-realm.sh       # asserts server emits `basic` (bug)
│   ├── assert-with-realm.sh     # asserts server emits `basic realm="Application"`
│   ├── run-legacy-client.sh     # runs HttpClient 4.1.1 with full wire log
│   └── run-end-to-end.sh        # full deterministic demo (both scenarios back-to-back)
├── captured-logs/               # wire logs captured by run-end-to-end.sh
└── pom.xml
```

## Requirements

- JDK 17+ (tested on OpenJDK 25 / GraalVM CE)
- Maven 3.9+
- `curl`

## Quickstart — full deterministic demo

```sh
./scripts/run-end-to-end.sh
```

The script:

1. Kills anything on port 8082.
2. Builds the server and the legacy client if needed.
3. **Scenario 1 (bug):** ensures `quarkus.http.auth.realm` is commented out, rebuilds, starts the
   server, captures the server header and a full HttpClient 4.1.1 wire log.
4. **Scenario 2 (fixed):** uncomments `quarkus.http.auth.realm=Application`, rebuilds, restarts,
   captures the same.
5. Restores the property to the bug-by-default state on exit.

Full wire logs land under [`captured-logs/`](captured-logs/).

### Expected output (verbatim)

```
============================================================
Scenario 1: BUG — quarkus.http.auth.realm UNSET
============================================================
  server WWW-Authenticate:
    www-authenticate: basic

  legacy-client (HttpClient 4.1.1):
    << "www-authenticate: basic[\r][\n]"
    << www-authenticate: basic
    [client] ERROR: org.apache.http.client.ClientProtocolException: null

============================================================
Scenario 2: FIXED — quarkus.http.auth.realm=Application set
============================================================
  server WWW-Authenticate:
    www-authenticate: basic realm="Application"

  legacy-client (HttpClient 4.1.1):
    << "www-authenticate: basic realm="Application"[\r][\n]"
    << www-authenticate: basic realm="Application"
    >> "Authorization: Basic dXNlcjpwYXNzd29yZA==[\r][\n]"
    >> Authorization: Basic dXNlcjpwYXNzd29yZA==
    [client] RESULT: success (credentials accepted)
```

The key observation: in **Scenario 1** the legacy client never sends `Authorization`. It throws
`ClientProtocolException: null` while trying to parse the malformed Basic challenge. In **Scenario 2**
the same client retries with `Authorization: Basic <base64>` and gets `200 OK`.

## Manual reproduction (step by step)

### Step 1 — reproduce the bug

Make sure `quarkus.http.auth.realm` is **not** set in `src/main/resources/application.properties`
(it is commented out by default), then:

```sh
mvn -DskipTests package
java -jar target/quarkus-app/quarkus-run.jar
```

In a second shell:

```sh
curl -i http://localhost:8082/hello
```

Expected:

```http
HTTP/1.1 401 Unauthorized
www-authenticate: basic
content-length: 0
```

Authenticated request still works — the bug only affects the challenge header:

```sh
curl -i -u user:password http://localhost:8082/hello
# HTTP/1.1 200 OK
# hello
```

Now run the legacy client:

```sh
./scripts/run-legacy-client.sh
```

The client receives the 401, cannot parse the Basic challenge, and exits with
`ClientProtocolException: null` — no second request is ever made.

### Step 2 — demonstrate the mitigation

Uncomment the last line of `src/main/resources/application.properties`:

```properties
quarkus.http.auth.realm=Application
```

Rebuild and restart:

```sh
mvn -DskipTests package
java -jar target/quarkus-app/quarkus-run.jar
```

Now:

```sh
curl -i http://localhost:8082/hello
```

```http
HTTP/1.1 401 Unauthorized
www-authenticate: basic realm="Application"
content-length: 0
```

And the legacy client now retries with credentials and gets `200 OK`:

```sh
./scripts/run-legacy-client.sh
```

> **Note about configuration.** Even though `quarkus.http.auth.realm` is documented as a
> runtime-overridable Quarkus property, the demo uses the value baked into `application.properties`
> and rebuilds when toggling, because passing `-Dquarkus.http.auth.realm=...` or the equivalent
> `QUARKUS_HTTP_AUTH_REALM` env var was observed not to affect the rendered challenge in the
> fast-jar layout in 3.32.4. Mention this if you are reporting the issue upstream — it may be a
> separate concern worth checking.

## Source of the behaviour

`io.quarkus.vertx.http.runtime.security.BasicAuthenticationMechanism`
([source](https://github.com/quarkusio/quarkus/blob/main/extensions/vertx-http/runtime/src/main/java/io/quarkus/vertx/http/runtime/security/BasicAuthenticationMechanism.java)):

```java
private static final String BASIC = "basic";        // lowercase by design
private static final String BASIC_PREFIX = "basic "; // also lowercase

this.challenge = realmName == null
    ? BASIC
    : BASIC_PREFIX + "realm=\"" + realmName + "\"";
```

`realmName` is sourced from `quarkus.http.auth.realm`, which has no default. With it unset, the
challenge is the bare lowercase `basic` — no auth-param, contrary to RFC 7617 §2.

## Versions tested

- Quarkus `3.32.4` (any 3.x where `BasicAuthenticationMechanism` retains this shape behaves the
  same; `main` is unchanged at the time of writing).
- Apache HttpClient `4.1.1` for the legacy client (released 2011). Modern HttpClient (`4.5.5+`)
  tolerates the missing realm and would behave like a modern browser.
- Reproducible on OpenJDK 17, 21, and 25.

## Related upstream context

- [`quarkusio/quarkus#27291`](https://github.com/quarkusio/quarkus/issues/27291) removed the
  hardcoded default realm `"Quarkus"`. The motivation was to avoid leaking implementation hints
  on the wire. As a side effect, the default Basic challenge stopped including any `realm`
  parameter at all — and therefore stopped satisfying RFC 7617 §2 by default. This reproducer is
  intended to support a follow-up conversation on how to preserve the intent of #27291 while
  restoring scheme conformance and old-client interoperability.
