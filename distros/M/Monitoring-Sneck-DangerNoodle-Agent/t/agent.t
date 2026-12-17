#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp ();
use Digest::SHA ();
use MIME::Base64 ();
use Mojo::Message::Response;
use Monitoring::Sneck::DangerNoodle::Agent;

foreach my $good (qw(a web-01 web.01 web_01 a__b)) {
    ok( Monitoring::Sneck::DangerNoodle::Agent::valid_name($good),
        'valid: ' . $good );
}
foreach my $bad ( '', 'a--b', 'a.-b', '-a', 'a_', 'a:b' ) {
    ok( !Monitoring::Sneck::DangerNoodle::Agent::valid_name($bad),
        'invalid: "' . $bad . '"' );
}

ok(
    Monitoring::Sneck::DangerNoodle::Agent::check_endpoint(
        'https://dn.example.org:5443', 0
    ),
    'https endpoint'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent::check_endpoint(
            'http://dn.example.org', 0 );
        1;
    },
    'http refused'
);
ok(
    Monitoring::Sneck::DangerNoodle::Agent::check_endpoint(
        'http://dn.example.org', 1
    ),
    'http allowed'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent::check_endpoint( 'ftp://x', 1 );
        1;
    },
    'bad scheme'
);

my $dir  = tempdir( CLEANUP => 1 );
my $file = "$dir/agent.json";
Monitoring::Sneck::DangerNoodle::Agent::save_state( $file,
    { api_key => 'x' x 40 } );
is( ( stat($file) )[2] & 07777, 0600, 'state file is 0600' );
is( Monitoring::Sneck::DangerNoodle::Agent::load_state($file)->{api_key},
    'x' x 40, 'state round trip' );

# a link is written through, not replaced
{
    my $kept_dir = tempdir( CLEANUP => 1 );
    symlink( "$kept_dir/keyring.json", "$dir/keyring.json" );
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$dir/keyring.json", { job_id => 4 } );
    ok( -l "$dir/keyring.json", 'the link stays' );
    is( Monitoring::Sneck::DangerNoodle::Agent::load_state("$kept_dir/keyring.json")->{job_id},
        4, 'its target is written, made if missing' );
    is( ( stat("$kept_dir/keyring.json") )[2] & 07777, 0600, 'the target is 0600' );
}

ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => "$dir/nope" );
        1;
    },
    'new dies without state'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent->register(
            base_dir         => $dir,
            endpoint         => 'http://dn.example.org',
            registration_key => 'x',
            slug             => 'www',
            group            => 'web',
            instance         => 'web-01',
        );
        1;
    },
    'register refuses http'
);
like( $EVAL_ERROR, qr/explicitly allowed/, 'http refusal message' );

# sneck results
{
    my $sneck_hash = \&Monitoring::Sneck::DangerNoodle::Agent::sneck_hash;
    my %cache      = (
        version => 1,
        data    => {
            time     => 1,
            run_time => 0.5,
            checks   =>
              { http => { exit => 0, output => 'OK', run_time => 0.1 } },
            debugs     => { info => { exit => 0, output => 'a' } },
            compliance => {
                ssh =>
                  { exit => 0, last_ran => 5, cached => 0, run_time => 0.2 }
            },
        }
    );
    my $hash  = $sneck_hash->( \%cache );
    my %noisy = (
        version => 1,
        data    => {
            time     => 2,
            run_time => 0.9,
            checks   =>
              { http => { exit => 0, output => 'OK', run_time => 0.3 } },
            debugs     => { info => { exit => 0, output => 'b' } },
            compliance => {
                ssh =>
                  { exit => 0, last_ran => 9, cached => 1, run_time => 0.4 }
            },
        }
    );
    is( $sneck_hash->( \%noisy ), $hash,
        'sneck hash ignores times and debugs' );
    $noisy{data}{compliance}{ssh}{exit} = 2;
    isnt( $sneck_hash->( \%noisy ), $hash, 'sneck hash sees a exit change' );

    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint    => 'https://dn.example.org',
            slug        => 'www',
            group       => 'web',
            instance    => 'web-01',
            api_key     => 'k' x 40,
            sneck_cache => "$base/sneck.cache",
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my @sent;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        push( @sent, [ $path, $body{json} ] );
        return FakeResponse->new;
    };
    use warnings 'redefine';

    is( $agent->push_sneck, 0, 'no cache, nothing sent' );
    ok( !eval { $agent->push_sneck( force => 1 ); 1 },
        'forcing with no cache dies' );

    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/sneck.cache",
        \%cache );
    $agent->{sneck_checked} = undef;
    is( $agent->push_sneck, 1,               'sent' );
    is( $sent[-1][0],       '/api/v1/sneck', 'sent to the sneck route' );
    is( $sent[-1][1]{data}{checks}{http}{output}, 'OK', 'whole cache sent' );
    is( $agent->push_sneck, 0, 'not looked at again before sneck_interval' );
    $agent->{sneck_checked} = undef;
    is( $agent->push_sneck, 0, 'unchanged not sent' );

    $cache{data}{checks}{http}{exit} = 2;
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/sneck.cache",
        \%cache );
    $agent->{sneck_checked} = undef;
    is( $agent->push_sneck, 1, 'changed sent' );

    utime( time - 7200, time - 7200, "$base/sneck.cache" );
    $cache{data}{checks}{http}{exit} = 0;
    $agent->{sneck_checked} = undef;
    is( $agent->push_sneck,               0, 'stale cache not sent' );
    is( $agent->push_sneck( force => 1 ), 1, 'stale cache sent when forced' );

    $agent->{state}{sneck} = 0;
    $agent->{sneck_checked} = undef;
    is( $agent->push_sneck, 0, 'turned off' );
}

# version on poll and moves
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my @sent;
    my $reply = { poll_interval => 30, tasks => [], cancel => [] };
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        push( @sent, [ $path, $body{json} ] );
        return FakePollResponse->new($reply);
    };
    use warnings 'redefine';

    $agent->poll;
    is(
        $sent[-1][1]{version},
        $Monitoring::Sneck::DangerNoodle::Agent::VERSION,
        'version sent on poll'
    );
    is( $sent[-1][1]{boot_time}, $agent->boot_time, 'boot_time sent on poll' );
    is_deeply(
        $sent[-1][1]{signing},
        { enforced => 0, required => 1 },
        'signing not enforced sent on poll'
    );
    {
        open( my $signers, '>', "$base/allowed_signers" ) or die $OS_ERROR;
        close($signers);
        local $agent->{state}{allowed_signers}     = "$base/allowed_signers";
        local $agent->{state}{required_signatures} = 2;
        $agent->poll;
        is_deeply(
            $sent[-1][1]{signing},
            { enforced => 1, required => 2 },
            'signing enforced sent on poll'
        );
    }
    SKIP: {
        skip( 'boot time only read on Linux and FreeBSD', 1 )
          if $OSNAME ne 'linux' && $OSNAME ne 'freebsd';
        like( $agent->boot_time, qr/\A[1-9][0-9]+\z/, 'boot_time read' );
    }
    is( $agent->full_name, 'www:web:web-01', 'name unchanged' );

    $reply->{name} = { slug => 'www', group => 'db', instance => 'db--01' };
    $agent->poll;
    is( $agent->full_name, 'www:web:web-01', 'invalid move ignored' );

    $reply->{name} = { slug => 'www', group => 'db', instance => 'db-01' };
    $agent->poll;
    is( $agent->full_name, 'www:db:db-01', 'moved' );
    is(
        Monitoring::Sneck::DangerNoodle::Agent::load_state("$base/agent.json")
          ->{group},
        'db', 'move saved'
    );
}

# pulling the CMDB config via polls
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
            cmdb_dir => "$base/cmdb",
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my $json     = '{"ROLE":"web"}';
    my $revision = Digest::SHA::sha256_hex($json);
    my @sent;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        push( @sent, [ $path, $body{json} ] );
        return FakePollResponse->new(
            {
                files     => { 'cmdb.json' => MIME::Base64::encode_base64( $json, '' ) },
                full_name => 'www:web:web-01',
                revision  => $revision
            }
        ) if $path eq '/api/v1/cmdb';
        return FakePollResponse->new( { tasks => [], cancel => [] } );
    };
    use warnings 'redefine';

    is( $agent->cmdb_pull, 1, 'pulls by default' );
    $agent->poll;
    is_deeply( $sent[-1][1]{cmdb}, { revision => undef }, 'no revision sent without a copy' );
    is( $agent->pull_cmdb(undef),                   0, 'nothing said, nothing done' );
    is( $agent->pull_cmdb( { revision => undef } ), 0, 'none wanted and none had' );

    @sent = ();
    is( $agent->pull_cmdb( { revision => $revision } ), 1, 'a new revision pulled' );
    is_deeply( [ map { $_->[0] } @sent ], ['/api/v1/cmdb'], 'fetched' );
    is( File::Slurp::read_file("$base/cmdb/cmdb.json"), $json, 'and stored' );
    $agent->poll;
    is_deeply( $sent[-1][1]{cmdb}, { revision => $revision }, 'its revision sent on poll' );

    @sent = ();
    is( $agent->pull_cmdb( { revision => $revision } ), 0, 'the same revision not pulled again' );
    is_deeply( \@sent, [], 'nor fetched' );
    is( $agent->pull_cmdb( { revision => undef } ), 1, 'no system, removed' );
    ok( !-e "$base/cmdb/cmdb.json", 'copy gone' );

    {
        local $agent->{state}{cmdb_pull} = 0;
        is( $agent->cmdb_pull, 0, 'cmdb_pull off' );
        $agent->poll;
        ok( !exists( $sent[-1][1]{cmdb} ), 'no revision sent when off' );
    }
    {
        local $agent->{state}{job_types} = ['inventory'];
        is( $agent->cmdb_pull, 0, 'off when job_types leaves out cmdb_push' );
    }
    {
        open( my $signers, '>', "$base/allowed_signers" ) or die $OS_ERROR;
        close($signers);
        local $agent->{state}{allowed_signers} = "$base/allowed_signers";
        is( $agent->cmdb_pull, 1, 'on with signing enforced, cmdb_push being unsigned' );
        local $agent->{state}{unsigned_job_types} = ['inventory'];
        is( $agent->cmdb_pull, 0, 'off once cmdb_push needs signing' );
    }
}

# sneckary
{
    my $check = \&Monitoring::Sneck::DangerNoodle::Agent::sneckary_check;
    my %cache = (
        version => 1,
        data    => {
            time       => time + 60,
            checks     => { http => { exit => 0 }, disk => { exit => 2 } },
            compliance => {
                ssh_root => { exit => 0, control => 'CIS-5.2.10' },
                telnet   => { exit => 2, control => 'CIS-2.2.18', waived => 1 },
                cron     => { exit => 1, control => 'CIS-5.1.1' },
            },
        }
    );
    is( $check->( \%cache, ['http'] )->{result}, 'passed',
        'sneckary check ok' );
    is( $check->( \%cache, ['disk'] )->{result},
        'failed', 'sneckary check critical' );
    is( $check->( \%cache, ['compliance:CIS-2.*'] )->{result},
        'passed', 'waived compliance counts as ok' );
    is( $check->( \%cache, ['compliance:CIS-5.*'] )->{result},
        'failed', 'compliance by control' );
    is( $check->( \%cache, ['compliance:CIS-5.2.10'] )->{result},
        'passed', 'compliance by whole control' );
    is( $check->( \%cache, ['check:ssh_root'] )->{result},
        'failed', 'kind prefix limits it' );
    is( $check->( \%cache, [ 'http', '/^ssh/' ] )->{result},
        'passed', 'regex and many patterns' );
    like(
        $check->( \%cache, ['nope'] )->{detail},
        qr/matched nothing/,
        'pattern matching nothing fails'
    );
    like(
        $check->( \%cache, ['disk'] )->{detail},
        qr/check disk exited 2/,
        'detail names the check'
    );

    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint    => 'https://dn.example.org',
            slug        => 'www',
            group       => 'web',
            instance    => 'web-01',
            api_key     => 'k' x 40,
            sneck_cache => "$base/sneck.cache",
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/sneck.cache",
        \%cache );
    is( $agent->sneckary( patterns => ['http'], since => time )->{result},
        'passed', 'sneckary with a newer run' );
    $cache{data}{time} = time - 60;
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/sneck.cache",
        \%cache );
    is(
        $agent->sneckary( patterns => ['http'], since => time, timeout => 1 )
          ->{result},
        'timed_out',
        'sneckary times out without a newer run'
    );
}

# job type allowlist
{
    my $check = \&Monitoring::Sneck::DangerNoodle::Agent::check_job_types;
    ok( $check->(undef),                      'no job_types is fine' );
    ok( $check->( [ 'inventory', 'shell' ] ), 'known job types' );
    ok( $check->( ['reboot'] ), 'reboot is a known job type' );
    ok( !eval { $check->( ['nope'] ); 1 },    'unknown job type' );
    ok( !eval { $check->('shell'); 1 },       'job_types must be a array' );

    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint  => 'https://dn.example.org',
            slug      => 'www',
            group     => 'web',
            instance  => 'web-01',
            api_key   => 'k' x 40,
            job_types => [ 'inventory', 'sneck_fetch' ],
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    ok( $agent->job_type_allowed('inventory'), 'allowed job type' );
    ok( !$agent->job_type_allowed('shell'),    'not allowed job type' );

    my @sent;
    my $reply = {
        id          => 7,
        job_id      => 3,
        job_type    => 'shell',
        job_details => { run => 'touch ' . "$base/ran" }
    };
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        push( @sent, [ $path, $body{json} ] );
        if ( $path =~ /poll/ ) {
            return FakePollResponse->new( { tasks => [], cancel => [] } );
        }
        return FakePollResponse->new($reply);
    };
    use warnings 'redefine';

    $agent->poll;
    is_deeply(
        $sent[-1][1]{job_types},
        [ 'inventory', 'sneck_fetch' ],
        'job_types sent on poll'
    );
    is( $agent->run_task(7), 1, 'refused task handled' );
    ok( !-e "$base/ran", 'refused task not run' );
    my $meta = Monitoring::Sneck::DangerNoodle::Agent::load_state(
        "$base/outbox/7/meta.json");
    is( $meta->{state}, 'errored', 'refused task errored' );
    like(
        scalar( File::Slurp::read_file("$base/outbox/7/stderr") ),
        qr/not allowed by job_types/,
        'refusal says why'
    );
}

# a multi step of a type the server refuses as one is refused, job_types
# allowing it or not
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint  => 'https://dn.example.org',
            slug      => 'www',
            group     => 'web',
            instance  => 'web-01',
            api_key   => 'k' x 40,
            job_types => [ 'multi', 'ensure', 'shell' ],
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my %reply_of = (
        8 => {
            id          => 8,
            job_id      => 4,
            job_type    => 'multi',
            job_details => {
                steps => [
                    {
                        name     => 'outer',
                        job_type => 'multi',
                        details  => {
                            steps => [
                                {
                                    name     => 'inner',
                                    job_type => 'shell',
                                    details  => { run => 'touch ' . "$base/ran" }
                                }
                            ]
                        }
                    }
                ]
            }
        },
        9 => {
            id          => 9,
            job_id      => 5,
            job_type    => 'multi',
            job_details => {
                steps => [
                    {
                        name     => 'first',
                        job_type => 'shell',
                        details  => { run => 'touch ' . "$base/ran" }
                    },
                    { name => 'setup', job_type => 'ensure', details => {} }
                ]
            }
        },
    );
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        my ($task_id) = $path =~ /\/task\/([0-9]+)\/pickup\z/;
        return FakePollResponse->new( $reply_of{ $task_id // '' } // {} );
    };
    use warnings 'redefine';

    foreach my $refused (
        [ 8, qr/multi step outer is a multi, which can not be a step/ ],
        [ 9, qr/multi step setup is a ensure, which can not be a step/ ]
      )
    {
        my ( $task_id, $why ) = @{$refused};
        is( $agent->run_task($task_id), 1, 'nested task ' . $task_id . ' handled' );
        ok( !-e "$base/ran", 'no step of it run' );
        my $meta = Monitoring::Sneck::DangerNoodle::Agent::load_state(
            "$base/outbox/$task_id/meta.json");
        is( $meta->{state}, 'errored', 'errored' );
        like(
            scalar( File::Slurp::read_file("$base/outbox/$task_id/stderr") ),
            $why, 'saying why'
        );
    }

    my $other_task_id = 20;
    foreach my $step_type (
        qw(keyring_update api_key_update inventory sneck_fetch reboot cmdb_push agent_update)
      )
    {
        $reply_of{$other_task_id} = {
            id          => $other_task_id,
            job_id      => $other_task_id,
            job_type    => 'multi',
            job_details => {
                steps => [
                    {
                        name     => 'first',
                        job_type => 'shell',
                        details  => { run => 'touch ' . "$base/ran" }
                    },
                    { name => 'other', job_type => $step_type, details => {} }
                ]
            }
        };
        is( $agent->run_task($other_task_id), 1, $step_type . ' step task handled' );
        ok( !-e "$base/ran", 'no step of it run' );
        like(
            scalar( File::Slurp::read_file("$base/outbox/$other_task_id/stderr") ),
            qr/multi step other is a \Q$step_type\E, which can not be a step/,
            'saying why'
        );
        $other_task_id++;
    }
}

# boot time parsing
{
    my $parse = \&Monitoring::Sneck::DangerNoodle::Agent::parse_boot_time;
    is( $parse->( proc_stat => "cpu  1 2 3\nbtime 1800000000\nprocesses 5\n" ),
        1800000000, 'btime from /proc/stat' );
    is(
        $parse->( kern_boottime => '{ sec = 1800000000, usec = 12 } Fri Jan 15 08:00:00 2027' ),
        1800000000, 'kern.boottime'
    );
    is( $parse->( proc_stat => "cpu  1 2 3\n" ), undef, 'no btime' );
    is( $parse->(), undef, 'nothing given' );
}

# reboot tasks hold off other tasks until the host goes down
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    ok( !$agent->reboot_pending, 'no reboot pending at first' );

    my @picked_up;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        if ( $path =~ m{/task/([0-9]+)/pickup} ) {
            push( @picked_up, $1 );
            return FakePollResponse->new(
                { id => $1, job_id => 3, job_type => 'reboot', job_details => { delay => 2 } } );
        }
        return FakePollResponse->new( { tasks => [ { id => 8 }, { id => 9 } ], cancel => [] } );
    };
    # Never the real shutdown.
    local *System::Tasks::run = sub {
        return { state => 'ok', exit => 0, start_time => time, end_time => time };
    };
    local *Monitoring::Sneck::DangerNoodle::Agent::flush_outbox = sub { return 0 };
    local *Monitoring::Sneck::DangerNoodle::Agent::push_inventory = sub { return 0 };
    local *Monitoring::Sneck::DangerNoodle::Agent::push_sneck     = sub { return 0 };
    use warnings 'redefine';

    my $before = time;
    is( $agent->once, 1, 'only the reboot task run' );
    is_deeply( \@picked_up, [8], 'the task after it not picked up' );
    ok( $agent->reboot_pending, 'reboot pending' );
    ok( $agent->{reboot_until} >= $before + 120 + $Monitoring::Sneck::DangerNoodle::Agent::REBOOT_GRACE,
        'held for the delay plus the grace' );
    is( $agent->once, 0, 'nothing run while pending' );

    $agent->{reboot_until} = time - 1;
    ok( !$agent->reboot_pending, 'tasks run again once the grace is over' );
}

# a inventory task's output is the agent's report, as the endpoint takes it
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        if ( $path =~ m{/task/([0-9]+)/pickup} ) {
            return FakePollResponse->new( { id => $1, job_id => 3, job_type => 'inventory', job_details => {} } );
        }
        return FakePollResponse->new( { tasks => [], cancel => [] } );
    };
    local *Monitoring::Sneck::DangerNoodle::Agent::collect_inventory = sub {
        return { format_version => 1, system => { hostname => 'web-01' } };
    };
    use warnings 'redefine';

    is( $agent->run_task(12), 1, 'inventory task run' );
    my $stdout = File::Slurp::read_file("$base/outbox/12/stdout");
    is( $stdout, '{"format_version":1,"system":{"hostname":"web-01"}}', 'its output is the report' );
    ok( !defined($System::Tasks::Type::inventory::REPORT), 'REPORT not left set' );
}

# a task's details handed to System::Tasks as UTF-8 bytes, its result kept as text
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
        }
    );
    my $agent =
      Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my $ran_details;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        if ( $path =~ m{/task/([0-9]+)/pickup} ) {
            # As Mojo decodes the pickup, text.
            return FakePollResponse->new(
                {
                    id          => $1,
                    job_id      => 3,
                    job_type    => 'shell',
                    job_details => { run => "echo caf\x{e9}", env => { "MOTD" => "\x{2713}" } }
                }
            );
        }
        return FakePollResponse->new( { tasks => [], cancel => [] } );
    };
    local *System::Tasks::run = sub {
        my ( $tasks, %opts ) = @_;
        $ran_details = $opts{task}{job_details};
        return {
            state        => 'ok',
            exit         => 0,
            step_results => [ { name => 'motd', summary => "wrote Jos\xC3\xA9", detail => "Jos\xE9" } ],
        };
    };
    use warnings 'redefine';

    is( $agent->run_task(13), 1, 'task run' );
    is_deeply(
        $ran_details,
        { run => "echo caf\xC3\xA9", env => { MOTD => "\xE2\x9C\x93" } },
        'its details given as UTF-8 bytes'
    );
    my $meta = Monitoring::Sneck::DangerNoodle::Agent::load_state("$base/outbox/13/meta.json");
    is_deeply(
        $meta->{step_results},
        [ { name => 'motd', summary => "wrote Jos\x{e9}", detail => "Jos\xE9" } ],
        'its result kept as text, what is not UTF-8 left be'
    );
}

# base dir mode and group
{
    my $base_dir_perms = \&Monitoring::Sneck::DangerNoodle::Agent::_base_dir_perms;
    my $parent         = tempdir( CLEANUP => 1 );
    my $base           = "$parent/base";
    my $own_gid        = ( split( ' ', $EGID ) )[0];

    $base_dir_perms->( $base, undef, undef );
    is( ( stat($base) )[2] & 07777, 0700, 'base dir made 0700 by default' );
    is( ( stat($base) )[5], $own_gid, 'base dir gets the agent group by default' );

    $base_dir_perms->( $base, '750', $own_gid );
    is( ( stat($base) )[2] & 07777, 0750, 'base dir mode set' );

    foreach my $bad ( '0770', '0757', '0640', 'rwx', '07500' ) {
        ok( !eval { $base_dir_perms->( $base, $bad, undef ); 1 }, 'base_dir_mode ' . $bad . ' refused' );
    }
    ok( !eval { $base_dir_perms->( $base, '0750', 'no-such-group-here' ); 1 }, 'unknown base_dir_group refused' );
    like( $EVAL_ERROR, qr/is not a group/, 'unknown group message' );
    is( ( stat($base) )[2] & 07777, 0750, 'refused settings leave the mode be' );

    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint      => 'https://dn.example.org',
            slug          => 'www',
            group         => 'web',
            instance      => 'web-01',
            api_key       => 'k' x 40,
            base_dir_mode => '0710',
        }
    );
    Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    is( ( stat($base) )[2] & 07777, 0710, 'new sets base_dir_mode' );
}

# the inventory hash leaves out dynamic ARP entries
{
    my $inventory_hash = \&Monitoring::Sneck::DangerNoodle::Agent::inventory_hash;
    my %report         = ( host => { name => 'web-01' } );
    is( $inventory_hash->( \%report ),
        Digest::SHA::sha256_hex( JSON->new->utf8->canonical(1)->encode( \%report ) ),
        'without arp, the hash of the canonical JSON' );

    my $static = {
        interface => 'em0',
        family    => 'inet',
        address   => '192.0.2.1',
        mac       => '00:00:5e:00:53:01',
        permanent => 1
    };
    my $dynamic = { %{$static}, address => '192.0.2.9', mac => '00:00:5e:00:53:09', permanent => 0 };
    my $hash = $inventory_hash->( { %report, arp => [$static] } );
    is( $inventory_hash->( { %report, arp => [ $static, $dynamic ] } ), $hash,
        'dynamic entries do not count' );
    isnt( $inventory_hash->( { %report, arp => [] } ), $hash, 'a static entry going counts' );
    isnt(
        $inventory_hash->( { %report, arp => [ { %{$static}, mac => '00:00:5e:00:53:02' } ] } ),
        $hash, 'a static entry changing counts'
    );
    my $learned = { bridge => 'bridge0', port => 'tap0', mac => '00:00:5e:00:53:20', permanent => 0 };
    is( $inventory_hash->( { %report, arp => [$static], bridge_fdb => [$learned] } ),
        $inventory_hash->( { %report, arp => [$static], bridge_fdb => [] } ),
        'learned bridge entries do not count' );

    my $client = { interface => 'wlan0', mac => '00:00:5e:00:53:30', signal => -50 };
    my $seen   = { bssid => '00:00:5e:00:53:31', ssid => 'Neighbor', signal => -80 };
    is( $inventory_hash->( { %report, wireless_stations => [$client], wireless_seen => [$seen] } ),
        $inventory_hash->( { %report, wireless_stations => [], wireless_seen => [] } ),
        'Wi-Fi clients and networks seen do not count' );
    my $station = { name => 'wlan0', mode => 'station', ssid => 'Home', signal => -48, tx_bitrate => 144.4 };
    my $station_hash = $inventory_hash->( { %report, wireless_interfaces => [$station] } );
    is( $inventory_hash->( { %report, wireless_interfaces => [ { %{$station}, signal => -60, tx_bitrate => 72 } ] } ),
        $station_hash, 'a station\'s signal and bitrate do not count' );
    isnt( $inventory_hash->( { %report, wireless_interfaces => [ { %{$station}, ssid => 'Work' } ] } ),
        $station_hash, 'joining another network counts' );
    is( $station->{signal}, -48, 'the report is not changed' );
}

# inventory kept locally
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
        }
    );
    my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my $sends = 0;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect = sub { return { host => { name => 'web-01' } } };
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub { $sends++; return FakeResponse->new };
    use warnings 'redefine';

    is( $agent->push_inventory( force => 1 ), 1, 'inventory sent' );
    my $raw    = File::Slurp::read_file( "$base/inventory.json", binmode => ':raw' );
    my $status = Monitoring::Sneck::DangerNoodle::Agent::load_state("$base/inventory.status.json");
    is( $raw, '{"host":{"name":"web-01"}}', 'inventory.json is the canonical JSON' );
    is( $status->{hash}, Digest::SHA::sha256_hex($raw), 'status hash is that of inventory.json' );
    is( ( stat("$base/inventory.json") )[2] & 07777, 0600, 'inventory.json is 0600' );

    unlink("$base/inventory.json");
    $agent->{inventory_collected} = 0;
    is( $agent->push_inventory, 0, 'unchanged inventory not sent' );
    is( $sends, 1, 'only one send' );
    ok( -f "$base/inventory.json", 'inventory.json written even when not sent' );
}

# a inventory that could not be sent, tried again without collecting it again
{
    my $base = tempdir( CLEANUP => 1 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            endpoint => 'https://dn.example.org',
            slug     => 'www',
            group    => 'web',
            instance => 'web-01',
            api_key  => 'k' x 40,
        }
    );
    my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my $collects = 0;
    my $name     = 'web-01';
    my $endpoint = 'down';
    my @sent;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect = sub {
        $collects++;
        return { host => { name => $name } };
    };
    local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
        my ( $self, $path, %body ) = @_;
        push( @sent, $body{json}{host}{name} );
        die("connection refused\n") if $endpoint eq 'down';
        return Mojo::Message::Response->new->code(502) if $endpoint eq '502';
        return FakeResponse->new;
    };
    use warnings 'redefine';

    ok( !eval { $agent->push_inventory; 1 }, 'endpoint down' );
    is( $EVAL_ERROR, "inventory push failed: connection refused\n", 'saying why' );
    is( $agent->push_inventory, 0, 'not tried again before the retry is due' );
    is( scalar(@sent), 1, 'so not sent' );

    $agent->{inventory_unsent}{retry_at} = 0;
    $endpoint = '502';
    ok( !eval { $agent->push_inventory; 1 }, 'a error reply' );
    like( $EVAL_ERROR, qr/\Ainventory push failed: 502 /, 'saying it' );
    ok( $agent->{inventory_unsent}{retry_at} > time, 'and tried again later' );

    $agent->{inventory_unsent}{retry_at} = 0;
    $endpoint = 'up';
    is( $agent->push_inventory, 1, 'sent once it is up' );
    is( $collects, 1, 'the one collected, not collected again' );
    is_deeply( \@sent, [ 'web-01', 'web-01', 'web-01' ], 'each try sent it' );
    ok( !exists( $agent->{inventory_unsent} ), 'nothing left to send' );
    is( Monitoring::Sneck::DangerNoodle::Agent::load_state("$base/inventory.status.json")->{hash},
        Monitoring::Sneck::DangerNoodle::Agent::inventory_hash( { host => { name => 'web-01' } } ), 'noted as sent' );
    is( $agent->push_inventory, 0, 'then nothing until the next is due' );

    # a failed send after a task is tried again too
    $endpoint = 'down';
    $name     = 'web-01b';
    ok( !eval { $agent->push_inventory( force => 1 ); 1 }, 'a forced one not sent' );
    ok( defined( $agent->{inventory_unsent} ), 'kept for later' );

    # the next one collected replaces it
    $agent->{inventory_collected} = 0;
    $endpoint = 'up';
    $name     = 'web-01c';
    is( $agent->push_inventory, 1, 'the next collected sent' );
    is( $sent[-1], 'web-01c', 'the new one, not the one waiting' );
    ok( !exists( $agent->{inventory_unsent} ), 'which is gone' );
}

# streaming tries the new API key then the old one, as requests do
{
    my $base = tempdir( CLEANUP => 1 );
    my %identity = (
        endpoint => 'https://dn.example.org',
        slug     => 'www',
        group    => 'web',
        instance => 'web-01',
        api_key  => 'k' x 40,
    );
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json", { %identity, api_key_new => 'n' x 40 } );
    my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::Stream::start = sub { return };
    use warnings 'redefine';

    my $task   = { id => 4, job_type => 'shell', stream => 1 };
    my $stream = $agent->_stream( $task, "$base/out" );
    is_deeply( $stream->{api_keys}, [ 'n' x 40, 'k' x 40 ], 'the new key, then the old' );
    is_deeply( $stream->{headers}, { 'X-DangerNoodle-Name' => 'www:web:web-01' }, 'the key left to the stream' );
    is( $stream->{url}, 'wss://dn.example.org/api/v1/task/4/stream', 'for the task' );

    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json", {%identity} );
    $agent  = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    $stream = $agent->_stream( $task, "$base/out" );
    is_deeply( $stream->{api_keys}, [ 'k' x 40 ], 'only the key it has with none pending' );
}

# the CMDB dir is the agent's own only without cmdb_dir set
{
    my $base = tempdir( CLEANUP => 1 );
    my %identity = (
        endpoint => 'https://dn.example.org',
        slug     => 'www',
        group    => 'web',
        instance => 'web-01',
        api_key  => 'k' x 40,
    );
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json", {%identity} );
    my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    is( $agent->{tasks}{cmdb_own_dir}, 1, 'the default dir is its own' );

    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json",
        { %identity, cmdb_dir => '/usr/local/etc/dn' } );
    $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    is( $agent->{tasks}{cmdb_own_dir}, 0, 'one set is not' );

    # pulled, the same
    my %stored;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::CMDB::store = sub { %stored = @_; return () };
    local *Monitoring::Sneck::DangerNoodle::Agent::_request    = sub {
        return FakePollResponse->new( { files => {}, full_name => 'www:web:web-01', revision => 'a' } );
    };
    use warnings 'redefine';
    $agent->pull_cmdb( { revision => 'a' } );
    is( $stored{own_dir}, 0, 'and pulling goes by it too' );
}

# the inventory settings, as given to collect, and those that are gone
{
    my $base     = tempdir( CLEANUP => 1 );
    my %identity = ( endpoint => 'https://dn.example.org', slug => 'www', group => 'web', instance => 'web-01', api_key => 'k' x 40 );
    Monitoring::Sneck::DangerNoodle::Agent::save_state(
        "$base/agent.json",
        {
            %identity,
            inventory_skip    => [ 'host.fru', 'network.arp' ],
            inventory_oslvms  => ['users'],
            inventory_options => { storage => { zfs => { ignore => ['zroot/iocage/**'] } } },
            inventory_trust   => 0,
        }
    );
    my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );

    my %given;
    no warnings 'redefine';
    local *Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect = sub { %given = @_; return { host => {} } };
    local *Monitoring::Sneck::DangerNoodle::Agent::_request          = sub { return FakeResponse->new };
    use warnings 'redefine';

    $agent->push_inventory( force => 1 );
    is_deeply( $given{skip},    [ 'host.fru', 'network.arp' ], 'inventory_skip given as skip' );
    is_deeply( $given{oslvms},  ['users'],                     'inventory_oslvms as oslvms' );
    is_deeply( $given{options}, { storage => { zfs => { ignore => ['zroot/iocage/**'] } } }, 'inventory_options as options' );
    is( $given{trust}, 0, 'what is the agent\'s own still by name' );
    is_deeply( $given{trust_settings}{inventory}{skip}, [ 'host.fru', 'network.arp' ], 'and reported with its settings' );

    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json", {%identity} );
    $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    $agent->push_inventory( force => 1 );
    is_deeply(
        [ $given{skip}, $given{oslvms}, $given{options} ],
        [ [], [qw(packages storage.mounts locale)], {} ],
        'nothing set, nothing left out, the default inside OSLVMs'
    );

    # a setting that is gone is refused, not quietly dropped
    Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json",
        { %identity, inventory_listening => 0, inventory_zfs_ignore => ['zroot/tmp'] } );
    $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
    %given = ();
    ok( !eval { $agent->push_inventory( force => 1 ); 1 }, 'a setting that is gone, inventory not collected' );
    is(
        $EVAL_ERROR,
        "inventory_listening is no longer a setting, add \"network.listening\" to inventory_skip\n"
            . "inventory_zfs_ignore is no longer a setting, set ignore of zfs of storage in inventory_options\n",
        'saying each, and what to set instead'
    );
    is_deeply( \%given, {}, 'and nothing collected' );
    my $removed = \%Monitoring::Sneck::DangerNoodle::Agent::REMOVED_INVENTORY_SETTINGS;
    is( scalar( keys( %{$removed} ) ), 42, 'every setting that is gone known' );
    ok( !( grep { /\Ainventory_(?:skip|oslvms|options|areas|unit_drift|ssh_host_keys|trust|interval|resend)\z/ } keys( %{$removed} ) ),
        'none still taken among them' );
}

# switching to a new API key, only once DangerNoodle names the agent in a 2xx reply
{
    my $base = tempdir( CLEANUP => 1 );
    my $old  = 'o' x 40;
    my $new  = 'n' x 40;
    my $reply_of = sub {
        my ( $code, $authed_as ) = @_;
        my $response = Mojo::Message::Response->new;
        $response->code($code);
        $response->body('{}');
        if ( defined($authed_as) ) {
            $response->headers->header( 'X-DangerNoodle-Name' => $authed_as );
        }
        return $response;
    };
    foreach my $case (
        [ 'a 502 from a proxy', [ $reply_of->(502) ], [$new], 0 ],
        [ 'a 500 naming the agent', [ $reply_of->( 500, 'www:web:web-01' ) ], [$new], 0 ],
        [ 'a 200 not naming the agent', [ $reply_of->(200) ], [$new], 0 ],
        [ 'a 200 naming another', [ $reply_of->( 200, 'www:web:web-02' ) ], [$new], 0 ],
        [
            'a 401, then the old key taken',
            [ $reply_of->(401), $reply_of->( 200, 'www:web:web-01' ) ],
            [ $new, $old ], 0
        ],
        [ 'a 200 naming the agent', [ $reply_of->( 200, 'www:web:web-01' ) ], [$new], 1 ],
      )
    {
        my ( $what, $replies, $keys_sent, $switched ) = @{$case};
        Monitoring::Sneck::DangerNoodle::Agent::save_state(
            "$base/agent.json",
            {
                endpoint    => 'https://dn.example.org',
                slug        => 'www',
                group       => 'web',
                instance    => 'web-01',
                api_key     => $old,
                api_key_new => $new,
            }
        );
        my $agent =
          Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
        my $ua = FakeUserAgent->new( [ @{$replies} ] );
        $agent->{ua} = $ua;
        my $response = $agent->_request( '/api/v1/poll', json => {} );
        is( $response->code, $replies->[-1]->code, $what . ', its reply returned' );
        is_deeply( $ua->{keys_sent}, $keys_sent, $what . ', keys tried' );
        my $saved = Monitoring::Sneck::DangerNoodle::Agent::load_state("$base/agent.json");
        if ($switched) {
            is( $saved->{api_key}, $new, $what . ', switched to the new key' );
            ok( !exists( $saved->{api_key_new} ), $what . ', no key pending' );
        } else {
            is( $saved->{api_key},     $old, $what . ', the old key kept' );
            is( $saved->{api_key_new}, $new, $what . ', the new key still pending' );
        }
    }
}

done_testing;

package FakeUserAgent;
sub new { return bless { replies => $_[1], keys_sent => [] }, $_[0] }

sub post {
    my ( $self, $url, $headers ) = @_;
    push( @{ $self->{keys_sent} }, $headers->{'X-DangerNoodle-API-Key'} );
    return FakeTransaction->new( shift( @{ $self->{replies} } ) );
}

package FakeTransaction;
sub new { return bless { res => $_[1] }, $_[0] }
sub res { return $_[0]{res} }

sub error {
    my ($self) = @_;
    return undef if $self->{res}->is_success;
    return { code => $self->{res}->code, message => 'failed' };
}

package FakeResponse;
sub new        { return bless {}, $_[0] }
sub is_success { return 1 }
sub json       { return { changes => { checks => { changed => 1 } } } }

package FakePollResponse;
sub new        { return bless { json => $_[1] }, $_[0] }
sub is_success { return 1 }
sub json       { return $_[0]{json} }
