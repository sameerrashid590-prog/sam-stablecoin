const { createServer } = require('node:http');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');

const host = '127.0.0.1';
const port = 4173;
const page = '/sam-stablecoin-workspaces.html';

createServer((request, response) => {
  if (request.url !== '/' && request.url !== page) {
    response.writeHead(404).end();
    return;
  }
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    response.writeHead(405, { Allow: 'GET, HEAD' }).end();
    return;
  }

  const html = readFileSync(join(__dirname, page));
  response.writeHead(200, {
    'Content-Type': 'text/html; charset=utf-8',
    'Cache-Control': 'no-store'
  });
  response.end(request.method === 'HEAD' ? undefined : html);
}).listen(port, host, () => {
  console.log(`SAMUSD frontend: http://${host}:${port}/`);
});
