const http = require("http");
const fs = require("fs");
const path = require("path");

// App Service tells the app which port to listen on through PORT.
const port = process.env.PORT || 8080;
const environment = process.env.ENVIRONMENT || "local";

const server = http.createServer((req, res) => {
  fs.readFile(path.join(__dirname, "index.html"), "utf8", (err, html) => {
    if (err) {
      res.writeHead(500, { "Content-Type": "text/plain" });
      res.end("Could not load the game.");
      return;
    }
    // Show which environment this is (dev or prod) in the page title.
    const page = html.replace("<title>Snake</title>", `<title>Snake (${environment})</title>`);
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end(page);
  });
});

server.listen(port, () => {
  console.log(`Listening on port ${port} (${environment})`);
});
