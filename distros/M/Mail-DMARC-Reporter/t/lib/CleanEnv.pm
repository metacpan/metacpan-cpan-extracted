package CleanEnv;

# Keep the settings of whoever runs the tests out of them: new() reads
# configuration files from the home directory, and the environment

use strict;
use warnings;

use File::Temp qw(tempdir);

my $home = tempdir(CLEANUP => 1);
$ENV{'HOME'} = $home;
$ENV{'USERPROFILE'} = $home;
delete @ENV{ grep { /\A(?:Mail__|DMARC_|FAKE_SENDMAIL)/ || $_ eq 'SENDMAIL' } keys %ENV };

1;
