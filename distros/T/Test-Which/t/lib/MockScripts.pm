package MockScripts;

# Shared by the tests that create small shell scripts to act as programs

use strict;
use warnings;

use Exporter qw(import);
use File::Temp qw(tempdir);

our @EXPORT_OK = qw(can_run_scripts);

# False on Windows, and where the temporary folder does not allow programs
# to be run, such as a "noexec" mount
sub can_run_scripts {
	return 0 if $^O eq 'MSWin32';

	my $dir = tempdir(CLEANUP => 1);
	my $probe = "$dir/probe";

	open(my $fh, '>', $probe) or return 0;
	print $fh "#!/bin/sh\nexit 0\n";
	close $fh or return 0;
	chmod(0755, $probe) or return 0;

	return -x $probe && system($probe) == 0;
}

1;
