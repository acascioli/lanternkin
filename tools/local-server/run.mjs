// The server of this repository on this Mac, to try the app on the simulator.
// Usage: MAPS=https://a-server-with-maps node run.mjs <folder for the database>
// It prints the code for the first phone. Codes and positions are thrown away with the folder.
import { execFileSync, spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { createServer, request } from "node:http";
import { resolve } from "node:path";

const [port, inner] = [8790, 8791];
const folder = resolve(process.argv[2]);
const source = new URL("../../server/", import.meta.url).pathname;
mkdirSync(folder, { recursive: true });
if (!process.env.MAPS) console.log("Without MAPS the map has an empty background.");
execFileSync("go", ["build", "-o", `${folder}/server`, "."], { cwd: source, stdio: "inherit" });

const env = { DATABASE: `${folder}/test.db`, LISTEN: `127.0.0.1:${inner}` };
const server = spawn(`${folder}/server`, ["serve"], { env, stdio: "inherit" });
process.on("exit", () => server.kill());
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit());

createServer(async (incoming, outgoing) => {
  if (incoming.url.startsWith("/maps/")) {
    try {
      const answer = await fetch(process.env.MAPS + incoming.url);
      const headers = { "Content-Type": answer.headers.get("content-type") ?? "application/octet-stream", "Cache-Control": answer.headers.get("cache-control") ?? "max-age=3600" };
      outgoing.writeHead(answer.status, headers).end(Buffer.from(await answer.arrayBuffer()));
    } catch {
      outgoing.writeHead(502).end();
    }
    return;
  }
  const options = { host: "127.0.0.1", port: inner, method: incoming.method, path: incoming.url, headers: incoming.headers };
  const forward = request(options, (answer) => {
    outgoing.writeHead(answer.statusCode, answer.headers);
    answer.pipe(outgoing);
  });
  forward.on("error", () => outgoing.writeHead(502).end());
  incoming.pipe(forward);
}).listen(port, "127.0.0.1", () => {
  setTimeout(() => {
    const invite = execFileSync(`${folder}/server`, ["invite"], { env, encoding: "utf8" }).slice(0, 64);
    console.log(`porchlight:first?v=1&s=${encodeURIComponent(`http://127.0.0.1:${port}`)}&i=${invite}`);
  }, 500);
});
