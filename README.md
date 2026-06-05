# Quarkus Basic auth challenge missing `realm` — reproducer

Minimal, deterministic reproducer that proves two things:

1. **Quarkus 3.x emits a `WWW-Authenticate: basic` challenge with no `realm` parameter** when
   `quarkus.http.auth.basic=true` is set and `quarkus.http.auth.realm` is left unset. This
   does not satisfy the scheme-specific Basic requirements in
   [RFC 7617 §2](https://www.rfc-editor.org/rfc/rfc7617#section-2), which says:

   > The authentication parameter 'realm' is REQUIRED ([RFC7235], Section 2.2).
   > The authentication parameter 'charset' is OPTIONAL (see Section 2.1).

2. **Apache HttpClient before 4.4 (and therefore Apache Axis 1.4, SOAPUI ≤ 5.5, and similar
   legacy stacks) rejects such a challenge** because of a known bug fixed in
   [HTTPCLIENT-1604](https://issues.apache.org/jira/browse/HTTPCLIENT-1604).

The combination matches what can happen with legacy SOAP stacks calling a Quarkus service:
silent `401 Unauthorized` despite the credentials being correct.

This repo contains the exact, deterministic, root-cause-proven reproducer.

## Result matrix (the deterministic proof)

Same server, same code, same credentials. Only the HttpClient version differs.

| Client | Server emits `basic` (Quarkus default) | Server emits `basic realm="Application"` |
|---|---|---|
| **HttpClient 4.1.1** (legacy) | ❌ `ClientProtocolException: null` — no retry sent | ✅ `200 OK` |
| **HttpClient 4.5.5** (post-fix) | ✅ `200 OK` | ✅ `200 OK` |

Fixing either side resolves the integration. We fix the server side because legacy clients can't
be trivially upgraded.

### What we ruled out — casing alone does not matter

To make sure the bug is really about the **missing `realm`** and not about the **lowercase
`basic`**, the Quarkus server exposes four extra endpoints under `/challenge/*` that emit a
hand-crafted `WWW-Authenticate` header (bypassing the Quarkus security stack). Both clients
are then run against each:

| Challenge sent by server | Legacy 4.1.1 | Modern 4.5.5 |
|---|---|---|
| `basic`            (lowercase, no realm) | ❌ `ClientProtocolException` | ✅ success |
| `Basic`            (capitalized, no realm) | ❌ `ClientProtocolException` | ✅ success |
| `basic realm="App"` (lowercase + realm)  | ✅ success | ✅ success |
| `Basic realm="App"` (capitalized + realm, RFC-canonical) | ✅ success | ✅ success |

Capitalizing `Basic` does nothing on its own. The legacy client matches the scheme name
case-insensitively (`AuthSchemeBase.processChallenge` calls `equalsIgnoreCase`). What matters
for this legacy client is whether the challenge has **at least one parsed auth-param**. For Basic
conformance specifically, that parameter should be `realm`; `charset` is optional, not a
replacement for `realm`. [HTTPCLIENT-1604](https://issues.apache.org/jira/browse/HTTPCLIENT-1604)
addressed the empty-parameter client failure in HttpClient 4.4 Final by removing the
`if (elements.length == 0) throw …` branch in `RFC2617Scheme.parseChallenge`.

Run the matrix yourself: start the server (`java -jar target/quarkus-app/quarkus-run.jar`) and
then `./scripts/test-challenge-variations.sh`. The endpoints are implemented in
[`ChallengeVariantResource.java`](src/main/java/org/acme/ChallengeVariantResource.java) and live
behind a `permit` permission rule (see `application.properties`).

## Root cause (proven from source)

### Server side — `BasicAuthenticationMechanism` (Quarkus)

[Source on `main`](https://github.com/quarkusio/quarkus/blob/main/extensions/vertx-http/runtime/src/main/java/io/quarkus/vertx/http/runtime/security/BasicAuthenticationMechanism.java):

```java
private static final String BASIC = "basic";
private static final String BASIC_PREFIX = "basic ";

this.challenge = realmName == null
    ? BASIC
    : BASIC_PREFIX + "realm=\"" + realmName + "\"";
```

`realmName` is sourced from `quarkus.http.auth.realm`, which has no default. With it unset the
challenge is the bare lowercase `basic` — no `realm`, contrary to RFC 7617 §2's Basic-specific
requirements.

### Client side — `RFC2617Scheme` (Apache HttpClient)

**4.1.1** ([source @ rel/v4.1.1](https://github.com/apache/httpcomponents-client/blob/rel/v4.1.1/httpclient/src/main/java/org/apache/http/impl/auth/RFC2617Scheme.java)):

```java
@Override
protected void parseChallenge(
        final CharArrayBuffer buffer, int pos, int len) throws MalformedChallengeException {
    HeaderValueParser parser = BasicHeaderValueParser.DEFAULT;
    ParserCursor cursor = new ParserCursor(pos, buffer.length());
    HeaderElement[] elements = parser.parseElements(buffer, cursor);
    if (elements.length == 0) {
        throw new MalformedChallengeException("Authentication challenge is empty");  // <-- BUG
    }

    this.params = new HashMap<String, String>(elements.length);
    for (HeaderElement element : elements) {
        this.params.put(element.getName(), element.getValue());
    }
}
```

When the challenge is `basic` with no parameters, `parseElements` returns an empty array and
`RFC2617Scheme.parseChallenge` throws. The exception propagates up and the auth flow aborts
**before** any `Authorization` header is computed or sent. From the client caller's perspective
this surfaces as `ClientProtocolException: null`.

**4.5.5** ([source @ rel/v4.5.5](https://github.com/apache/httpcomponents-client/blob/rel/v4.5.5/httpclient/src/main/java/org/apache/http/impl/auth/RFC2617Scheme.java)):

```java
@Override
protected void parseChallenge(
        final CharArrayBuffer buffer, final int pos, final int len) throws MalformedChallengeException {
    final HeaderValueParser parser = BasicHeaderValueParser.INSTANCE;
    final ParserCursor cursor = new ParserCursor(pos, buffer.length());
    final HeaderElement[] elements = parser.parseElements(buffer, cursor);
    this.params.clear();
    for (final HeaderElement element : elements) {
        this.params.put(element.getName().toLowerCase(Locale.ROOT), element.getValue());
    }
}
```

The `if (elements.length == 0) throw …` is gone. Empty `elements` is now tolerated: the params map
is simply left empty. The Basic scheme is still selected, credentials from the
`CredentialsProvider` are used to compute `Authorization: Basic <base64>`, and the retry succeeds.

The fix landed in **HttpClient 4.4 Final** as [HTTPCLIENT-1604 "HttpClient fails Basic
Authentication when using RFC2617Scheme"](https://issues.apache.org/jira/browse/HTTPCLIENT-1604)
(resolved 26/Jan/2015).

### What the legacy stacks ship

- Apache Axis **1.4** (2005) ships its own `HttpClient`-equivalent SOAP transport, with the same
  family of parsing assumptions as pre-4.4 HttpClient. Behaves like 4.1.x in our observations.
- SOAPUI **5.5.0** embeds Apache HttpClient **4.1.1** — confirmed via the bundled `lib/`.
- SOAPUI **5.6.0+** embeds Apache HttpClient **4.5.5+** — already past the fix.

So a Quarkus service that emits the parameter-less `basic` challenge is fine with modern
browsers and modern HttpClient, but unreachable from Wildfly+Axis and from older SOAPUI
installations.

## What's in here

```
.
├── src/                         # Quarkus 3.32.4 server (single GET /hello, Basic auth)
│   └── main/
│       ├── java/org/acme/HelloResource.java
│       └── resources/application.properties
├── legacy-client/               # Standalone module: HttpClient 4.1.1 (pre-fix)
│   └── src/main/java/org/acme/LegacyClient.java
├── modern-client/               # Standalone module: HttpClient 4.5.5 (post-fix)
│   └── src/main/java/org/acme/ModernClient.java
├── scripts/
│   ├── assert-no-realm.sh       # asserts server emits `basic`
│   ├── assert-with-realm.sh     # asserts server emits `basic realm="Application"`
│   ├── run-legacy-client.sh     # HttpClient 4.1.1 with wire log
│   ├── run-modern-client.sh     # HttpClient 4.5.5 with wire log
│   └── run-end-to-end.sh        # full deterministic demo, all 4 combinations
├── captured-logs/               # wire logs from the most recent run
└── pom.xml
```

## Requirements

- JDK 17+ (tested on OpenJDK 25 / GraalVM CE)
- Maven 3.9+
- `curl`

## Quickstart — full demo

```sh
./scripts/run-end-to-end.sh
```

Runs the server in both states (no-realm and realm=Application) and both clients (4.1.1 and 4.5.5)
against each, then prints the matrix and saves all four wire logs under `captured-logs/`.

## Wire log highlights (from `captured-logs/`)

**`legacy-client-bug.log`** — HttpClient 4.1.1 against `WWW-Authenticate: basic`:

```
>> GET /hello HTTP/1.1
>> User-Agent: Apache-HttpClient/4.1.1 (java 1.5)
<< HTTP/1.1 401 Unauthorized
<< www-authenticate: basic
[client] ERROR: org.apache.http.client.ClientProtocolException: null
```

No `Authorization` is ever sent. The `MalformedChallengeException` thrown by
`RFC2617Scheme.parseChallenge` is wrapped by upstream auth-handling code into a
`ClientProtocolException`.

**`modern-client-bug.log`** — HttpClient 4.5.5 against the same `WWW-Authenticate: basic`:

```
>> GET /hello HTTP/1.1
>> User-Agent: Apache-HttpClient/4.5.5 (Java/...)
<< HTTP/1.1 401 Unauthorized
<< www-authenticate: basic

>> Authorization: Basic dXNlcjpwYXNzd29yZA==
<< HTTP/1.1 200 OK
```

Same server. The only difference is the embedded HttpClient version.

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
# HTTP/1.1 401 Unauthorized
# www-authenticate: basic
# content-length: 0

curl -i -u user:password http://localhost:8082/hello
# HTTP/1.1 200 OK
# hello

./scripts/run-legacy-client.sh
# ... ClientProtocolException ...

./scripts/run-modern-client.sh
# ... RESULT: success ...
```

### Step 2 — demonstrate the server-side mitigation

Restart the same built artifact with a runtime realm override:

```sh
java -Dquarkus.http.auth.realm=Application -jar target/quarkus-app/quarkus-run.jar
```

In a second shell:

```sh
curl -i http://localhost:8082/hello
# HTTP/1.1 401 Unauthorized
# www-authenticate: basic realm="Application"
# content-length: 0

./scripts/run-legacy-client.sh
# ... RESULT: success ...

./scripts/run-modern-client.sh
# ... RESULT: success ...
```

You can also set `quarkus.http.auth.realm=Application` in `application.properties` and rebuild.
The runtime override is useful for this reproducer because both scenarios can be demonstrated from
the same server artifact.

## Versions tested

- Quarkus `3.32.4`. Any 3.x where `BasicAuthenticationMechanism` keeps this shape behaves the same;
  `main` is unchanged at the time of writing.
- Apache HttpClient `4.1.1` (legacy client) and `4.5.5` (modern client).
- Reproducible on OpenJDK 17, 21, and 25.

## Ecosystem comparison

This is not intended as an argument from popularity, but it helps frame the maintainer trade-off.
A quick source/doc spot-check on 2026-06-05 shows mixed ecosystem behavior:

| Framework/library | Current behavior when it sends a Basic challenge |
|---|---|
| Spring Security | [Defaults to realm `"Realm"`](https://github.com/spring-projects/spring-security/blob/main/config/src/main/java/org/springframework/security/config/annotation/web/configurers/HttpBasicConfigurer.java) and [sends `Basic realm="..."`](https://github.com/spring-projects/spring-security/blob/main/web/src/main/java/org/springframework/security/web/authentication/www/BasicAuthenticationEntryPoint.java); current main also appends `charset="UTF-8"` by default. |
| Helidon HTTP Basic provider | [Defaults realm to `"helidon"` and builds `Basic realm="<realm>"`](https://github.com/helidon-io/helidon/blob/main/security/providers/http-auth/src/main/java/io/helidon/security/providers/httpauth/HttpBasicAuthProvider.java). |
| Gin (Go) | [Defaults empty realm to `"Authorization Required"` and sends `Basic realm="Authorization Required"`](https://github.com/gin-gonic/gin/blob/master/auth.go). |
| Express `basic-auth-connect` | [Defaults realm to `"Authorization Required"` and sends `Basic realm="<realm>"`](https://github.com/expressjs/basic-auth-connect/blob/master/index.js). |
| Micronaut Security | [Current challenge provider emits `Basic charset="UTF-8"` and adds `realm=<application-name>` only when the application name is configured](https://github.com/micronaut-projects/micronaut-security/blob/master/security/src/main/java/io/micronaut/security/authentication/BasicAuthWwwAuthenticateChallengeProvider.java); [official guide examples use `Basic realm="Micronaut Guide"`](https://guides.micronaut.io/latest/micronaut-security-basicauth-maven-groovy.html). |
| Fastify `@fastify/basic-auth` | [If `authenticate: true`, current code emits `Basic charset="UTF-8"` by default; if `authenticate: { realm: "..." }`, it emits `Basic realm="...", charset="UTF-8"`](https://github.com/fastify/fastify-basic-auth/blob/master/index.js). |

So the ecosystem is not perfectly uniform, and Quarkus already supports the realm-bearing path via
`quarkus.http.auth.realm`. The useful takeaway for the Quarkus issue is narrower: some frameworks
choose a default realm, while others make realm optional but document realm-bearing configuration.
That supports a conservative ask for Quarkus docs to make the interoperability consequence of the
unset default explicit.

## Related upstream context

- Quarkus [`quarkusio/quarkus#27291`](https://github.com/quarkusio/quarkus/issues/27291) removed
  the hardcoded default realm `"Quarkus"`. The motivation (avoiding implementation hints on the
  wire) is sound. The side effect is the current state: the default Basic challenge no longer
  satisfies RFC 7617 §2's required `realm`. This reproducer is intended to support a follow-up
  conversation on how to preserve the intent of #27291 while restoring scheme conformance and
  old-client interoperability.
- Apache HttpClient [HTTPCLIENT-1604](https://issues.apache.org/jira/browse/HTTPCLIENT-1604)
  "HttpClient fails Basic Authentication when using RFC2617Scheme" — the corresponding client-side
  fix, released in 4.4 Final (2015). The legacy stacks (Axis 1.4, SOAPUI ≤ 5.5) predate this and
  cannot be relied on to handle the parameter-less challenge.
