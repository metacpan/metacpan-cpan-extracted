use strict;
use warnings;

use File::Temp;
use Test::More tests => 3;

use lib 't';
use File::Path;
use Test::Utils;
use CGI::Cache;

my $TEMPDIR = File::Temp::tempdir();

#-----------------------------------------------------------------------------------------------------------------------

# Test 1-3: test disabling of output while caching
{
my $script = <<EOF;
use CGI::Cache;

CGI::Cache::setup( { cache_options => { cache_root => '$TEMPDIR' },
                     enable_output => 0 } );
CGI::Cache::set_key('test key');
CGI::Cache::start() or exit;

print "Test output 1\n";

sleep 2;
EOF

my $expected_stdout = "";
my $expected_stderr = '';
my $expected_cached = "Test output 1\n";
my $message = 'Disabled output';

my (undef, $test_script_name) = File::Temp::tempfile('cgi_test.cgi.XXXXX', TMPDIR=>1);

Init_For_Run($test_script_name, $script, 1);
Run_Script($test_script_name, $expected_stdout, $expected_stderr, $expected_cached, $message);

rmtree $TEMPDIR;
}
