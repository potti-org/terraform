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

export default {
  async fetch(request) {
    const url = new URL(request.url);
    url.hostname = ORIGIN_HOST;

    // potti.co cookies (session) must never travel to the storage provider.
    const headers = new Headers(request.headers);
    headers.delete("cookie");
    headers.delete("authorization");

    const isRead = request.method === "GET" || request.method === "HEAD";
    const cacheable = isRead && url.searchParams.has("response-cache-control");

    return fetch(url.toString(), {
      method: request.method,
      headers: headers,
      body: isRead ? null : request.body,
      redirect: "manual",
      cf: cacheable
        ? { cacheEverything: true }
        : { cacheTtlByStatus: { "100-599": -1 } },
    });
  },
};
