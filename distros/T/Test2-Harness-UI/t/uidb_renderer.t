# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database add_run/;

# The UIDB renderer marks its run broken when yath exits without calling finish(), and leaves a finished run alone.
# Each case runs in its own perl, so the check happens as a real program ends.

my $SCRIPT = <<'EOT';
use strict;
use warnings;
use Test2::Harness::UI::Config;
use Test2::Harness::Renderer::UIDB;
use POSIX ();

my ($dsn, $user, $pass, $run_id, $finish) = @ARGV;

my $config   = Test2::Harness::UI::Config->new(dbi_dsn => $dsn, dbi_user => $user, dbi_pass => $pass);
my $renderer = bless {config => $config, run => $config->orm->find(runs => $run_id), links => ''}, 'Test2::Harness::Renderer::UIDB';
$renderer->_started;

if ($finish) {
    $renderer->{processor} = bless {}, 'Finished';
    $renderer->finish;
}

# A forked child must not mark the run. It leaves with _exit(), since DBD::MariaDB closes the parent's
# connection when a child exits normally.
my $pid = fork // die "Could not fork: $!";
unless ($pid) {
    $renderer->_end_unfinished;
    POSIX::_exit(0);
}
waitpid($pid, 0);

package Finished;
sub finish { }
EOT

do_for_all_dbs {
    my ($db) = @_;

    my $config = new_database($db, 'uidb');
    my $orm    = $config->orm;

    my @creds  = map { $config->$_ // '' } qw/dbi_dsn dbi_user dbi_pass/;
    my $status = sub {
        my ($finish) = @_;
        my $run = add_run($orm, status => 'running')->{run_id};
        system($^X, '-Ilib', '-e', $SCRIPT, @creds, $run, $finish) and die "The renderer script failed: $?";
        my $row = $orm->find(runs => $run)->refresh;
        return [$row->field('status'), $row->field('error')];
    };

    is($status->(0), ['broken',  'Run did not finish'], "A run yath never finished is marked broken as yath exits");
    is($status->(1), ['running', undef],                "A finished run is left as the processor wrote it");
};

done_testing;
