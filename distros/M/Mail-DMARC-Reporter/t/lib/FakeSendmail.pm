package FakeSendmail;

# A stand-in for sendmail, written in Perl so that the tests also run on
# Windows, where neither shell scripts nor "#!" lines can be executed

use strict;
use warnings;

use Exporter qw(import);

our @EXPORT_OK = qw(fake_sendmail);

# Write the Perl code as a program and return the path to run it by
sub fake_sendmail
{
	my ($path, $code) = @_;

	my $windows = ($^O eq 'MSWin32');
	my $script = $windows ? "$path.pl" : $path;
	_write($script, "#!$^X\n$code\n");
	if(!$windows) {
		chmod(0755, $script) or die "Cannot chmod $script: $!";
		return $script;
	}

	# cmd.exe would read a forward slash as the start of an option
	my $batch = "$path.bat";
	_write($batch, qq{\@"$^X" "$script" %*\r\n});
	$batch =~ tr{/}{\\};
	return $batch;
}

# Raw, because a carriage return would spoil the "#!" line
sub _write
{
	my ($path, $content) = @_;

	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} $content;
	close($fh) or die "Cannot write $path: $!";
	return;
}

1;
