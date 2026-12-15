use strict;
use warnings;

use File::Temp;
use Test::More;

use lib 't';
use Test::Utils;
use File::Path;
use CGI::Cache;
use File::Basename;

my $TEMPDIR = File::Temp::tempdir();

#-----------------------------------------------------------------------------------------------------------------------

unless(eval 'require CGI::Carp')
{
  plan skip_all => 'CGI::Carp not installed';
  exit;
}

plan tests => 10;

#-----------------------------------------------------------------------------------------------------------------------

# Test 1-3: caching with default attributes
{
my $script = <<EOF;
use CGI::Cache;
use CGI::Carp qw(fatalsToBrowser set_message);

CGI::Cache::setup({ cache_options => { cache_root => '$TEMPDIR' } });
CGI::Cache::set_key('test key');
CGI::Cache::start() or exit;

die ("Good day to die\n");
EOF

my (undef, $test_script_name) = File::Temp::tempfile('cgi_test.cgi.XXXXX', TMPDIR=>1);

my $short_script_name = fileparse($test_script_name);

# One error page and one timestamp: CGI::Carp's handler must run only once
my $expected_stdout = qr/\A[^<]*Content-type: text\/html.*<pre>Good day to die\n<\/pre>(?!.*Software error)/si;
my $expected_stderr = qr/\A\[[^\]]+:[^\]]+\] \Q$short_script_name\E: Good day to die\n\z/;
my $expected_cached = undef;
my $message = "CGI::Carp not caching with default attributes";

Init_For_Run($test_script_name, $script, 1);
Run_Script($test_script_name, $expected_stdout, $expected_stderr, $expected_cached, $message);
}

#-----------------------------------------------------------------------------------------------------------------------

# Test 4 There should be nothing in the cache directory until we actually cache something
ok(!defined(<$TEMPDIR/*>), 'Empty cache directory until something cached');

#-----------------------------------------------------------------------------------------------------------------------

# Test 5-7: caching with default attributes
{
my $script = <<EOF;
use CGI::Cache;
use CGI::Carp qw(fatalsToBrowser set_message);

CGI::Cache::setup({ cache_options => { cache_root => '$TEMPDIR' } });
CGI::Cache::set_key('test key');
CGI::Cache::start() or exit;

print ("Good day to live\n");
EOF

my $expected_stdout = "Good day to live\n";
my $expected_stderr = '';
my $expected_cached = "Good day to live\n";
my $message = "CGI::Carp caching with default attributes";

my (undef, $test_script_name) = File::Temp::tempfile('cgi_test.cgi.XXXXX', TMPDIR=>1);

Init_For_Run($test_script_name, $script, 1);
Run_Script($test_script_name, $expected_stdout, $expected_stderr, $expected_cached, $message);
}

#-----------------------------------------------------------------------------------------------------------------------

# Test 8-10: an exception caught by eval doesn't prevent caching
{
my $script = <<EOF;
use CGI::Cache;
use CGI::Carp qw(fatalsToBrowser);

CGI::Cache::setup({ cache_options => { cache_root => '$TEMPDIR' } });
CGI::Cache::set_key('test key');
CGI::Cache::start() or exit;

eval { die "Caught\\n" };
print "Good day to live\\n";
EOF

my $expected_stdout = "Good day to live\n";
my $expected_stderr = '';
my $expected_cached = "Good day to live\n";
my $message = "CGI::Carp caching after a caught exception";

my (undef, $test_script_name) = File::Temp::tempfile('cgi_test.cgi.XXXXX', TMPDIR=>1);

Init_For_Run($test_script_name, $script, 1);
Run_Script($test_script_name, $expected_stdout, $expected_stderr, $expected_cached, $message);
}

#-----------------------------------------------------------------------------------------------------------------------

# Cleanup
rmtree $TEMPDIR;
