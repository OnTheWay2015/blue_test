const https = require("https");
const net = require("net");

// 1) Direct HTTPS reachability (Node uses OpenSSL, ignores WinINET proxy)
const url = "https://www.baidu.com";
https.get(url, { timeout: 15000 }, (r) => {
  console.log("HTTPS " + url + " -> status " + r.statusCode);
  r.resume();
  r.on("end", () => tcpTests());
}).on("error", (e) => {
  console.log("HTTPS " + url + " -> ERROR " + (e.code || e.message));
  tcpTests();
});

// 2) Raw TCP 443 to a few hosts
function tcpTests() {
  const hosts = ["www.baidu.com", "api.weixin.qq.com", "www.zhihu.com"];
  let done = 0;
  hosts.forEach((h) => {
    const s = net.connect({ host: h, port: 443, timeout: 8000 }, () => {
      console.log("TCP " + h + ":443 OK");
      s.destroy();
      if (++done === hosts.length) process.exit(0);
    });
    s.on("timeout", () => {
      console.log("TCP " + h + ":443 TIMEOUT");
      s.destroy();
      if (++done === hosts.length) process.exit(0);
    });
    s.on("error", (e) => {
      console.log("TCP " + h + ":443 ERR " + e.code);
      if (++done === hosts.length) process.exit(0);
    });
  });
}
