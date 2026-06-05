package org.acme;

import jakarta.ws.rs.GET;
import jakarta.ws.rs.HeaderParam;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import jakarta.ws.rs.core.Response;

/**
 * Endpoints that bypass the Quarkus security stack and emit a hand-crafted
 * WWW-Authenticate header so we can isolate casing vs. realm presence
 * independently of `BasicAuthenticationMechanism`.
 *
 * The path prefix `/challenge/*` is configured as `permit` in application.properties
 * so the Quarkus security layer doesn't intercept the response.
 *
 * Each variant returns:
 *   - 200 "hello"  if the request carries Authorization: Basic dXNlcjpwYXNzd29yZA==
 *                  (i.e. base64("user:password"))
 *   - 401 with the variant-specific WWW-Authenticate otherwise
 */
@Path("/challenge")
public class ChallengeVariantResource {

    private static final String EXPECTED_CRED = "Basic dXNlcjpwYXNzd29yZA==";

    private Response respond(String challenge, String authHeader) {
        if (EXPECTED_CRED.equals(authHeader)) {
            return Response.ok("hello", MediaType.TEXT_PLAIN).build();
        }
        return Response.status(401).header("WWW-Authenticate", challenge).build();
    }

    @GET
    @Path("/lowercase-no-realm")
    public Response lowercaseNoRealm(@HeaderParam("Authorization") String auth) {
        return respond("basic", auth);
    }

    @GET
    @Path("/capitalized-no-realm")
    public Response capitalizedNoRealm(@HeaderParam("Authorization") String auth) {
        return respond("Basic", auth);
    }

    @GET
    @Path("/lowercase-with-realm")
    public Response lowercaseWithRealm(@HeaderParam("Authorization") String auth) {
        return respond("basic realm=\"App\"", auth);
    }

    @GET
    @Path("/capitalized-with-realm")
    public Response capitalizedWithRealm(@HeaderParam("Authorization") String auth) {
        return respond("Basic realm=\"App\"", auth);
    }
}
