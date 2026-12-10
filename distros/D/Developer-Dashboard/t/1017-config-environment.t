use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Collector;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::CollectorRunner;

# R601 (tracker item 56, Michael's feature): a config.json command
# entry gains an optional environment block. Instead of prefixing
# the command string (DEMO_TIMEOUT=30 DEMO_TOTAL_TIMEOUT=420
# DEMO_SERVER=demo-host d2 demo.service.status), the entry declares an
# environment object with the pairs and the command stays plain;
# the runner sets those variables in the command's own environment
# when it runs. Existing prefixed entries keep working as today.
#
# The seam is the collector job: CollectorRunner::run_once threads
# the job's existing env field into the command's environment, but
# nothing reads a job's environment field today, so an entry that
# declares one has its pairs silently ignored - the command runs
# without them. That is the red this file pins.
#
# The probe command is the t/07 env-job shape: perl prints the
# variables directly, so no shell spelling is involved, and single
# quotes keep $ENV{...} literal under both sh and PowerShell.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

# Control the ambient state for the three variables under test:
# with any of them already defined in the caller's environment,
# the assertions below would judge the caller's shell instead of
# the runner. Deleted locally for this run,
# so every assertion measures only what the runner itself does.
delete local @ENV{qw(DEMO_TIMEOUT DEMO_TOTAL_TIMEOUT DEMO_SERVER)};

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
);
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::Collector->new( paths => $paths );
my $ind      = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner   = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => $ind,
    paths      => $paths,
);

my $probe = q{perl -e 'print join(q{|}, map { defined $ENV{$_} ? $ENV{$_} : q{UNSET} } qw(DEMO_TIMEOUT DEMO_TOTAL_TIMEOUT DEMO_SERVER))'};

# The environment block is honoured: the command stays plain and
# the runner sets the declared pairs in the command's environment.
{
    my $result = $runner->run_once(
        {
            name        => 'demo.collector',
            command     => $probe,
            cwd         => 'home',
            environment => {
                DEMO_TIMEOUT       => '30',
                DEMO_TOTAL_TIMEOUT => '420',
                DEMO_SERVER        => 'demo-host',
            },
        }
    );
    is( $result->{exit_code}, 0, 'environment-block entry runs' );
    is( $result->{stdout}, '30|420|demo-host',
        'the command sees the environment block pairs' );
}

# Isolation: the block belongs to that entry's run only. A later
# entry without a block sees none of the values, and the runner's
# own process environment is untouched.
{
    my $result = $runner->run_once(
        {
            name    => 'plain.collector',
            command => $probe,
            cwd     => 'home',
        }
    );
    is( $result->{exit_code}, 0, 'entry without a block runs' );
    is( $result->{stdout}, 'UNSET|UNSET|UNSET',
        'an entry without a block behaves exactly as today' );
    ok( ( $ENV{DEMO_SERVER} // '' ) ne 'demo-host',
        'the block does not leak into the runner process environment' );
}

# Preserve: an entry whose command string carries the old-style
# prefix behaves exactly as it does today. The prefix is shell
# spelling, so this control runs where the shell accepts it.
SKIP: {
    skip 'command-string prefixes are sh spelling, not accepted by the Windows shell', 2
        if $^O eq 'MSWin32';
    my $result = $runner->run_once(
        {
            name    => 'prefixed.collector',
            command => q{DEMO_SERVER=demo-host perl -e 'print $ENV{DEMO_SERVER}'},
            cwd     => 'home',
        }
    );
    is( $result->{exit_code}, 0, 'prefixed entry still runs' );
    is( $result->{stdout}, 'demo-host',
        'prefixed entry behaves exactly as today' );
}

done_testing();

__END__

=head1 NAME

t/1017-config-environment.t - pins the config-entry environment block (R601)

=head1 PURPOSE

Pins Michael's item 56 feature: a config.json command entry may
declare an environment object whose pairs the runner sets in the
command's own environment, so the command string stays plain.

=head1 WHY IT EXISTS

Today the only way to give a collector command variables is to
prefix the command string, which is shell spelling baked into
configuration. The ruling moves the pairs into a declared block.
Nothing reads an entry's environment field today, so the pairs
are silently ignored; this file fails on exactly that until the
runner honours the block.

=head1 WHEN TO USE

Run it when changing CollectorRunner, CommandRunner, or the
config entry shape for command entries.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1017-config-environment.t

=head1 WHAT USES IT

The R601 TDD cycle: Faye's pin first, Robin's implementation
against it, then the five-leg Jenkins proof.

=head1 EXAMPLES

The demo.collector job in this file is Michael's own example
shape: DEMO_TIMEOUT, DEMO_TOTAL_TIMEOUT and DEMO_SERVER declared in
the block, the command left plain.

=head1 EXPECTED STATE

On current master the environment-block assertion fails (the
command sees UNSET for all three variables) and every control
passes. Once the runner honours the block, the file passes in
full on every leg; the prefixed-entry control skips on Windows,
where the prefix spelling never worked.

=cut
