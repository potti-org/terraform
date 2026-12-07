// media.potti.co -> OVH object storage.
//
// The app presigns URLs for the bucket's real host (AWS_TEMPORARY_URL only swaps the
// host in the final URL), so the SigV4 signature stays valid once this snippet points
// the request back at that host. Cloudflare Pro cannot override the Host header with
// an Origin Rule, hence a snippet.
//
// Only URLs carrying response-cache-control are cached at the edge: the app adds it to
// the day-stable thumbnail URLs (ShouldGenerateImage). Short-lived document links
// (PDF, invoices) never reach the edge cache, so an expired link stays dead.
// The cache key is the full URL, signature included: nobody gets a cached object
// without a valid signed URL.

const ORIGIN_HOST = "${origin_host}";
const MAX_EDGE_SECONDS = 86400;

// Seconds left on a SigV4 query signature (X-Amz-Date + X-Amz-Expires), or
// null when the URL carries none.
function signatureSecondsLeft(params) {
  const date = params.get("X-Amz-Date");
  const expires = Number(params.get("X-Amz-Expires"));
  const parts = date ? /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$/.exec(date) : null;
  if (!parts || !Number.isFinite(expires)) {
    return null;
  }
  const signedAt = Date.UTC(+parts[1], +parts[2] - 1, +parts[3], +parts[4], +parts[5], +parts[6]);
  return Math.floor((signedAt + expires * 1000 - Date.now()) / 1000);
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    url.hostname = ORIGIN_HOST;

    // potti.co cookies (session) must never travel to the storage provider.
    const headers = new Headers(request.headers);
    headers.delete("cookie");
    headers.delete("authorization");

    // A cached copy must die with its signature: refuse an expired link
    // before the cache is consulted, and never keep a file past expiry.
    const remaining = signatureSecondsLeft(url.searchParams);
    if (remaining !== null && remaining <= 0) {
      return new Response("Link expired", { status: 403 });
    }

    const isRead = request.method === "GET" || request.method === "HEAD";
    const cacheable = isRead && remaining !== null && url.searchParams.has("response-cache-control");

    return fetch(url.toString(), {
      method: request.method,
      headers: headers,
      body: isRead ? null : request.body,
      redirect: "manual",
      cf: cacheable
        // Only successful answers are kept: a storage error must not stick to the link.
        ? { cacheEverything: true, cacheTtlByStatus: { "200-299": Math.min(remaining, MAX_EDGE_SECONDS), "300-599": -1 } }
        : { cacheTtlByStatus: { "100-599": -1 } },
    });
  },
};
