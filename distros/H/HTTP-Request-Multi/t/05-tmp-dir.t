#!perl
# Parsing with $TMP_DIR set must keep its files in $TMP_DIR, tidy them
# up, and notice when $TMP_DIR changes.
use strict;
use warnings;
use Test::More;
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use HTTP::Request;
use HTTP::Request::Multi;

my $cwd = getcwd;
my $run = tempdir(CLEANUP => 1);
chdir $run or die "Can't chdir to $run: $!";

sub files_in { my $dir = shift; opendir(my $dh, $dir) or die "$dir: $!"; return grep { !/^\.\.?$/ } readdir $dh }

my %in  = (1 => HTTP::Request->new(POST => "http://example.com/1", [], "one"),
           2 => HTTP::Request->new(POST => "http://example.com/2", [], "two"));
my $req = HTTP::Request::Multi->create_request("http://example.com/multi", \%in);

my %out;

for my $n (1, 2) {
    my $tmp = tempdir(CLEANUP => 1);
    local $HTTP::Request::Multi::TMP_DIR = $tmp;
    %out = HTTP::Request::Multi->parse_request($req);
    is($out{1}->content, "one", "parses with TMP_DIR set ($n)");
    is($out{2}->content, "two", "... and gets every part ($n)");
    is_deeply([files_in($tmp)], [], "... and leaves nothing in TMP_DIR ($n)");
    is_deeply([files_in($run)], [], "... or in the current directory ($n)");
}

{
    my $tmp = tempdir(CLEANUP => 1);
    local $HTTP::Request::Multi::TMP_DIR = $tmp;
    my $bad = $req->clone;
    (my $content = $bad->content) =~ s/^Multipart-Request-ID: 2$/Multipart-Request-ID: 1/m;
    $bad->content($content);
    eval { HTTP::Request::Multi->parse_request($bad) };
    like($@, qr/more than one part/, "a bad message croaks with TMP_DIR set");
    is_deeply([files_in($tmp)], [], "... and leaves nothing in TMP_DIR");
    is_deeply([files_in($run)], [], "... or in the current directory");
}

# Last, so that a parser left over from the runs above would show up here
%out = HTTP::Request::Multi->parse_request($req);
is($out{2}->content, "two", "parses without a TMP_DIR");
is_deeply([files_in($run)], [], "... and writes no files");

chdir $cwd;
done_testing;
