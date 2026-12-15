use strict;
use warnings;

use File::Path;
use File::Temp;
use Test::More tests => 6;

use lib 't';
use Test::Utils;
use CGI::Cache;

my $TEMPDIR = File::Temp::tempdir();

#-----------------------------------------------------------------------------------------------------------------------

# Every way of writing to the captured STDOUT is both shown and cached, and none of them fail
{
  my $script = <<'EOF';
use CGI::Cache;

CGI::Cache::setup({ cache_options => { cache_root => 'TEMPDIR' } });
CGI::Cache::set_key('handles');
CGI::Cache::start() or exit;

binmode STDOUT, ':raw' or die "binmode failed\n";
print 'fileno ', (fileno(STDOUT) == 1 ? 'ok' : 'wrong'), "\n" or die "print failed\n";
syswrite STDOUT, "syswrite\n";
printf "%s\n", 'printf';

{
  local ($,, $\) = ('-', "\n");
  print 'a', 'b';
}
EOF
  $script =~ s/TEMPDIR/$TEMPDIR/;

  my (undef, $test_script_name) = File::Temp::tempfile('cgi_test.cgi.XXXXX', TMPDIR => 1);
  my $expected = "fileno ok\nsyswrite\nprintf\na-b\n";

  Init_For_Run($test_script_name, $script, 1);
  Run_Script($test_script_name, $expected, '', $expected, 'Writing to STDOUT');
}

#-----------------------------------------------------------------------------------------------------------------------

# printf to STDERR goes to STDERR, and prevents caching
{
  my $script = <<'EOF';
use CGI::Cache;

CGI::Cache::setup({ cache_options => { cache_root => 'TEMPDIR' } });
CGI::Cache::set_key('stderr printf');
CGI::Cache::start() or exit;

print "output\n";
printf STDERR "error %d\n", 1;
EOF
  $script =~ s/TEMPDIR/$TEMPDIR/;

  my (undef, $test_script_name) = File::Temp::tempfile('cgi_test.cgi.XXXXX', TMPDIR => 1);

  Init_For_Run($test_script_name, $script, 1);
  Run_Script($test_script_name, "output\n", "error 1\n", undef, 'printf to STDERR');
}

#-----------------------------------------------------------------------------------------------------------------------

rmtree $TEMPDIR;
