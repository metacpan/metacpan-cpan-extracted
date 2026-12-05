use strict;
use warnings;
use Test2::V0;
use File::Temp qw(tempdir);
use App::PPerlbrew::HTTP qw(http_get http_download http_user_agent_command);

# A local client fixture can produce a partial response and then fail. This
# is difficult to reproduce reliably with a live server or a file:// URL.
my $tmp = tempdir(CLEANUP => 1);
open my $fixture, '>', "$tmp/curl" or die $!;
print {$fixture} <<'CLIENT';
#!/bin/sh
set -eu
while [ "$1" != -o ]; do shift; done
output=$2
url=$3
if [ "$output" = - ]; then
    printf '%s' "$url"
else
    printf '%s' "$url" > "$output"
fi
case $url in */incomplete) exit 18 ;; esac
CLIENT
close $fixture or die $!;
chmod 0755, "$tmp/curl" or die $!;
local $ENV{PATH} = "$tmp:$ENV{PATH}";
local $App::PPerlbrew::HTTP::HTTP_USER_AGENT_PROGRAM = 'curl';

my $url = q{https://example.invalid/a'b?x=1&y=two};
my $path = "$tmp/tester's download";
is(http_get($url, sub { "<$_[0]>" }), "<$url>", 'GET passes the literal URL and returns the callback result');
is(http_download($url, $path), 0, 'download accepts a plain path containing spaces and quotes');
open my $saved, '<', $path or die $!;
is(scalar <$saved>, $url, 'the client receives the URL as one argument');
close $saved or die $!;
like(dies { http_download($url, $path) }, qr/already exists/, 'existing download is preserved');

my $called = 0;
like(dies { http_get("$url/incomplete", sub { $called++ }) }, qr/exit 18/, 'GET reports an incomplete transfer');
is($called, 0, 'the callback receives only complete responses');
like(http_download("$url/incomplete", "$tmp/partial"), qr/Exit code: 18/, 'download preserves client status during cleanup');
ok(!-e "$tmp/partial", 'failed download is removed');

local $App::PPerlbrew::HTTP::HTTP_VERBOSE = 1;
my ($program, $command) = http_user_agent_command(get => { url => $url });
is($program, 'curl', 'command formatting preserves the program name');
like($command, qr/ --verbose /, 'formatted command reflects verbosity');
done_testing;
