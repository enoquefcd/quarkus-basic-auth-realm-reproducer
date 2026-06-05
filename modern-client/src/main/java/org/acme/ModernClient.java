package org.acme;

import org.apache.http.HttpResponse;
import org.apache.http.auth.AuthScope;
import org.apache.http.auth.UsernamePasswordCredentials;
import org.apache.http.client.CredentialsProvider;
import org.apache.http.client.methods.HttpGet;
import org.apache.http.impl.client.BasicCredentialsProvider;
import org.apache.http.impl.client.CloseableHttpClient;
import org.apache.http.impl.client.HttpClients;
import org.apache.http.util.EntityUtils;

/**
 * Identical behavioural counterpart to LegacyClient, but using Apache HttpClient 4.5.5
 * (which contains the fix from HTTPCLIENT-1604).
 *
 * Same server, same credentials, same code shape — only the HttpClient version differs.
 * Demonstrates that with the fix, the parameter-less `basic` challenge is accepted and
 * authentication completes successfully.
 *
 * Behaviour against the bug server (challenge = "basic"):
 *   - parseChallenge() leaves the params map empty without throwing
 *   - the Basic scheme is selected, Attempt 2 sends Authorization: Basic <base64>
 *   - server returns 200 OK
 */
public class ModernClient {

    public static void main(String[] args) {
        String url = (args.length > 0) ? args[0] : "http://localhost:8082/hello";
        String username = (args.length > 1) ? args[1] : "user";
        String password = (args.length > 2) ? args[2] : "password";

        System.out.println("[client] HttpClient 4.5.5 - GET " + url + " as " + username);

        CredentialsProvider credsProvider = new BasicCredentialsProvider();
        credsProvider.setCredentials(
            AuthScope.ANY,
            new UsernamePasswordCredentials(username, password)
        );

        try (CloseableHttpClient http = HttpClients.custom()
                .setDefaultCredentialsProvider(credsProvider)
                .build()) {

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
        }
    }
}
