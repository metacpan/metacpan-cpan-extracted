#!/usr/bin/env perl
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Brett Estrade
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
use 5.016;
use strict;
use warnings;
use CGI::Tiny;
use PETSGI;
use PETSGI::Page qw(page text);
use PETSGI::BrowserInfo qw(browser_request cgi_download);

# The editable application is here, below the generated FatPacker block.
# Only use single-line printable text in this example.
sub greeting {
    return page {
        text 'HELLO FROM YOUR OWN WEB HOST!';
        text 'POWERED BY PERL PETSGI';
    };
}

exit if cgi_download('hello');

if (browser_request() ||
    (($ENV{REQUEST_METHOD}//'') =~ /\A(?:GET|HEAD)\z/ &&
     ($ENV{QUERY_STRING}//'') eq 'setup=1' && !length($ENV{PATH_INFO}//''))) {
    my $html = <<'HTML';
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Hello World | PETSGI</title>
<style>
:root{color-scheme:dark}body{margin:0;background:#111a15;color:#eff5ef;font:16px/1.6 system-ui,sans-serif}main{max-width:760px;margin:auto;padding:40px 24px}h1{line-height:1.2}h2{margin-top:2rem}a{color:#b7f4ba}button{font:inherit;font-weight:bold;background:#b7f4ba;color:#102617;border:0;padding:10px 16px;border-radius:5px;cursor:pointer}pre{background:#07120c;color:#b7f4ba;border:1px solid #385542;padding:14px;white-space:pre-wrap;overflow-wrap:anywhere}li{margin:.4em 0}footer{border-top:1px solid #45614b;padding-top:16px;margin-top:32px;color:#b4c5b6}
</style></head><body><main>
<h1>Your PETSGI application is running</h1>
<p>Perl CGI generated this page. Check that your host also returns an intact native BASIC program.</p>
<button id="check" type="button">Run connection check</button>
<pre id="results" role="status" aria-live="polite">Select Run connection check. If JavaScript is disabled, download the PRG and test it on the X16.</pre>
<p><a href="?download=1" download="HELLO.PRG">Download HELLO.PRG</a></p>
<h2>Run on Commander X16</h2>
<p>Enable native Meatloaf in X16 For All Time. Use its device number (10 in this example). From BASIC READY enter:</p>
<pre id="command">LOAD"HTTP://YOUR-DOMAIN/CGI-BIN/HELLO.CGI",10
RUN</pre>
<p>Expected screen: HELLO FROM YOUR OWN WEB HOST! and POWERED BY PERL PETSGI. The serialcard loader can also open this CGI using its URL editor, with plain HTTP.</p>
<h2>HTTP and HTTPS</h2>
<p>This read-only example contains no personal data. HTTP is unencrypted; use it only for public content on a trusted server. HTTPS provides encryption and server authentication when certificates are validated. A modern browser may support HTTPS while a Commodore network device or loader requires plain HTTP. Forced HTTPS redirects or compression can interfere with legacy clients. Test the exact protocol on the actual device.</p>
<p id="scheme"></p>
<p><a href="http://petsgi.org/downloads/standalone/hello.cgi" download="hello.cgi">Download published single-file CGI</a> &middot; <a href="http://petsgi.org/shared-hosting/index.html#examples">Deployment instructions</a></p>
<footer>Powered by Perl PETSGI &middot; <a href="https://github.com/oodler577/p5-PETSGI/wiki">Documentation and examples</a></footer>
</main>
<script>
(function () {
  "use strict";
  const url = new URL(location.href);
  url.search = ""; url.hash = "";
  const result = document.getElementById("results");
  const command = document.getElementById("command");
  const button = document.getElementById("check");
  command.textContent = 'LOAD"' + url.href.toUpperCase() + '",10\nRUN';
  document.getElementById("scheme").textContent = location.protocol === "https:"
    ? "This page is using HTTPS. Use the displayed HTTPS URL only if your client supports it. The serialcard loader needs HTTP."
    : "This page is using plain HTTP. Do not submit private or sensitive data.";
  function verifyPrg(b) {
    if (b.length < 8 || b.length > 4096 || b[0] !== 1 || b[1] !== 8) return false;
    let offset = 2, previous = -1;
    while (offset + 2 <= b.length) {
      const link = b[offset] + 256 * b[offset + 1];
      if (!link) return previous >= 0 && offset + 2 === b.length;
      const next = link - 0x0801 + 2;
      if (next < offset + 6 || next + 2 > b.length || b[next - 1] !== 0) return false;
      const num = b[offset + 2] + 256 * b[offset + 3];
      if (num <= previous || num > 63999) return false;
      for (let i = offset + 4; i < next - 1; ++i) if (b[i] === 0) return false;
      previous = num; offset = next;
    }
    return false;
  }
  async function run() {
    button.disabled = true;
    let lines = ["PASS: Perl CGI returned the setup page."];
    let good = true;
    const note = (ok, name) => { lines.push((ok ? "PASS: " : "FAIL: ") + name); good = good && ok; };
    result.textContent = "Checking GET and HEAD...";
    try {
      const opts = {headers: {Accept: "application/octet-stream"}, cache: "no-store", redirect: "error"};
      const get = await fetch(url.href, opts);
      const b = new Uint8Array(await get.arrayBuffer());
      const head = await fetch(url.href, {...opts, method: "HEAD"});
      note(get.status === 200 && head.status === 200, "Native GET and HEAD returned HTTP 200");
      note(/^application\/octet-stream(?:;|$)/i.test(get.headers.get("Content-Type") || ""), "Binary PRG Content-Type");
      const identity = r => !r.headers.get("Content-Encoding") || r.headers.get("Content-Encoding").toLowerCase() === "identity";
      note(identity(get) && identity(head), "Uncompressed responses");
      note(get.headers.get("Content-Length") === String(b.length) && head.headers.get("Content-Length") === String(b.length), "GET and HEAD Content-Length match " + b.length + " bytes");
      note(verifyPrg(b), "X16 load address and linked BASIC lines");
    } catch (err) { note(false, "Native request failed or redirected: " + err.message); }
    lines.push(good ? "Server checks passed. Now LOAD and RUN on the X16." : "Check CGI permissions, redirects, compression and Content-Length with your host.");
    result.textContent = lines.join("\n"); button.disabled = false;
  }
  button.addEventListener("click", run);
})();
</script></body></html>
HTML
    cgi {
        $_->set_response_type('text/html;charset=UTF-8');
        $_->add_response_header('Cache-Control'=>'no-store');
        $_->add_response_header('Vary'=>'Accept, X-PETSGI-Loader');
        $_->add_response_header('X-Content-Type-Options'=>'nosniff');
        $_->add_response_header('Content-Length'=>length($html)) if $_->method eq 'HEAD';
        $_->render(html=>$html);
    };
    exit;
}
# A static view has no state or write operations. The adapter handles GET/HEAD.
PETSGI->run_x16_pages(hello => \&greeting);
