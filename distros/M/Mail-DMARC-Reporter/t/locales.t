use strict;
use warnings;

use Errno qw(ENOENT);
use File::Temp qw(tempdir);
use POSIX qw(setlocale LC_ALL);
use Test::More;
use lib 'lib', 't/lib';
use CleanEnv;

use Mail::DMARC::Reporter;

my $dir = tempdir(CLEANUP => 1);
my $reporter = Mail::DMARC::Reporter->new(db => ':memory:');
my $original = setlocale(LC_ALL);

# Errors must be raised, carrying the operating system's text, in any locale
foreach my $locale (qw(en_US.UTF-8 de_DE.UTF-8 ja_JP.UTF-8)) {
	SKIP: {
		local $ENV{'LC_ALL'} = $locale;
		skip("$locale is not available", 2) unless(setlocale(LC_ALL, $locale));

		# Ask Perl for the message, so it matches what the module will see
		my $expected = do { local $! = ENOENT; "$!" };

		ok(!eval { $reporter->import_history("$dir/missing"); 1 }, "$locale: a missing history file is an error");
		like($@, qr/\Q$expected\E/, "$locale: the error gives the system message");
	}
}
setlocale(LC_ALL, $original);

done_testing();
