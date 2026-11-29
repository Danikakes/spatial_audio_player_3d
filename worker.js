// Serves the docs from build/site, and the browser demo at /demo/game/ from the R2 bucket.
// The Demo docs page at /demo/ shows the game in an iframe.

const GAME = "/demo/game/";

const TYPES = {
  html: "text/html; charset=utf-8",
  js: "text/javascript; charset=utf-8",
  wasm: "application/wasm",
  pck: "application/octet-stream",
  png: "image/png",
  svg: "image/svg+xml",
  json: "application/json",
};

// The demo runs on threads, which browsers only allow on cross-origin isolated pages. The Demo page needs the
// same headers as the game, or the game can't use threads inside its iframe.
function isolate(headers) {
  headers.set("Cross-Origin-Opener-Policy", "same-origin");
  headers.set("Cross-Origin-Embedder-Policy", "require-corp");
  headers.set("Cross-Origin-Resource-Policy", "same-origin");
}

async function serveGame(request, env, path) {
  let key = decodeURIComponent(path.slice(GAME.length));
  if (key === "" || key.endsWith("/")) key += "index.html";
  // The export sits at the top of the bucket. Anything in a folder is only for the deploy, not for download.
  if (key.includes("/")) {
    return new Response("Not found", { status: 404 });
  }
  const object = await env.DEMO.get(key);
  if (object === null) {
    return new Response("Not found", { status: 404 });
  }

  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set("ETag", object.httpEtag);
  if (!headers.has("Content-Type")) {
    headers.set("Content-Type", TYPES[key.split(".").pop()] ?? "application/octet-stream");
  }
  isolate(headers);
  // Every export reuses the same file names, so always check for a newer copy. Unchanged files come back as 304.
  headers.set("Cache-Control", "no-cache");
  if (request.headers.get("If-None-Match") === object.httpEtag) {
    return new Response(null, { status: 304, headers });
  }
  return new Response(object.body, { headers });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === GAME.slice(0, -1)) {
      return Response.redirect(url.origin + GAME, 301);
    }
    if (url.pathname.startsWith(GAME)) {
      return serveGame(request, env, url.pathname);
    }

    const response = await env.ASSETS.fetch(request);
    if (url.pathname === "/demo/" || url.pathname === "/demo/index.html") {
      const page = new Response(response.body, response);
      isolate(page.headers);
      return page;
    }
    return response;
  },
};
