package org.acme;

import org.apache.http.HttpResponse;
import org.apache.http.auth.AuthScope;
import org.apache.http.auth.UsernamePasswordCredentials;
import org.apache.http.client.methods.HttpGet;
import org.apache.http.impl.client.DefaultHttpClient;
import org.apache.http.util.EntityUtils;

/**
 * Minimal client using Apache HttpClient 4.1.1 (released 2011).
 *
 * Demonstrates that this version of HttpClient cannot authenticate against a
 * server whose Basic challenge omits the `realm` parameter (RFC 7617 §2).
 *
 * Behaviour matrix:
 *   server emits `WWW-Authenticate: basic`                  -> 401, no retry with Authorization
 *   server emits `WWW-Authenticate: basic realm="..."`      -> 401 then retry, 200 OK
 *
 * Usage:
 *   java -jar target/legacy-client.jar [URL]
 *
 * Wire logging is enabled by default via SimpleLog system properties set
 * in the runner script. Look for `>> Authorization: Basic ...` to confirm
 * whether the client sent credentials on the retry.
 *
 * Exit codes:
 *   0 - request succeeded (200 OK)
 *   1 - request failed (401 or other non-2xx)
 *   2 - unexpected error
 */
public class LegacyClient {

    public static void main(String[] args) {
        String url = (args.length > 0) ? args[0] : "http://localhost:8082/hello";
        String username = (args.length > 1) ? args[1] : "user";
        String password = (args.length > 2) ? args[2] : "password";

        System.out.println("[client] HttpClient 4.1.1 - GET " + url + " as " + username);

        DefaultHttpClient http = new DefaultHttpClient();
        try {
            http.getCredentialsProvider().setCredentials(
                AuthScope.ANY,
                new UsernamePasswordCredentials(username, password)
            );

            HttpResponse response = http.execute(new HttpGet(url));
            int status = response.getStatusLine().getStatusCode();
            String body = (response.getEntity() != null)
                ? EntityUtils.toString(response.getEntity()) : "";

            System.out.println("[client] status: " + status);
            System.out.println("[client] body  : " + body);

            if (status >= 200 && status < 300) {
                System.out.println("[client] RESULT: success (credentials accepted)");
                System.exit(0);
            } else {
                System.out.println("[client] RESULT: failure (status " + status + ")");
                System.exit(1);
            }
        } catch (Exception e) {
            System.out.println("[client] ERROR: " + e.getClass().getName() + ": " + e.getMessage());
            System.exit(2);
        } finally {
            http.getConnectionManager().shutdown();
        }
    }
}
