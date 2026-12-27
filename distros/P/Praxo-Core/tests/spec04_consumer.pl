use strict;
use warnings;
use Cwd qw(abs_path);
use Test::More;
use Praxo::Core ();
use Praxo::Contract04::Config ();
use Praxo::Contract04::Delegation ();

is(Praxo::Core::version(), '0.21.0', 'installed source version');
is(Praxo::Core::spec_version(), '0.4.0', 'installed contract version');
my $root = abs_path($ENV{PRAXO_INSTALL_ROOT} // die 'installation root required');
for my $module (sort grep {m{\APraxo/}} keys %INC) {
    my $path = abs_path($INC{$module});
    ok(index($path, "$root/") == 0, "installed origin $module") or diag($path);
}
done_testing;
