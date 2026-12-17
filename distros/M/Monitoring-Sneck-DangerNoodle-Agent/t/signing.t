#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp ();
use JSON;
use Monitoring::Sneck::DangerNoodle::Agent;
use Monitoring::Sneck::DangerNoodle::Agent::Signing;

if ( !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' ) ) {
    plan skip_all => 'ssh-keygen not found';
}

my $dir = tempdir( CLEANUP => 1 );
foreach my $key_name (qw(jdoe jdoe_two asmith stranger)) {
    system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', $key_name,
        '-f', "$dir/$key_name" ) == 0
      or die('ssh-keygen failed');
}
my $public = sub { return scalar( File::Slurp::read_file("$dir/$_[0].pub") ) };
File::Slurp::write_file( "$dir/allowed_signers",
    map { $_->[0] . ' ' . $public->( $_->[1] ) }
      ( [ 'jdoe', 'jdoe' ], [ 'jdoe', 'jdoe_two' ], [ 'asmith', 'asmith' ] ) );
File::Slurp::write_file( "$dir/other_namespace",
    'jdoe namespaces="file" ' . $public->('jdoe') );
my $lines = sub { return [ split( /\n/, File::Slurp::read_file("$dir/$_[0]") ) ] };

# Builds a payload the way the server does.
my $now          = time;
my $make_payload = sub {
    my (%values) = @_;
    return JSON->new->ascii->canonical(1)->encode(
        {
            version     => 1,
            job_id      => 42,
            job_type    => 'shell',
            job_details => { run => 'uptime' },
            targets     => [ 'www:web:web-01', 'www:web:web-02' ],
            not_before  => $now - 60,
            not_after   => $now + 3600,
            salt        => 'ab' x 32,
            server_data => {},
            %values,
        }
    );
}; ## end $make_payload = sub
my $sign = sub {
    my ( $payload, $key_name, $namespace ) = @_;
    File::Slurp::write_file( "$dir/payload", $payload );
    unlink("$dir/payload.sig");
    system(
        'ssh-keygen', '-q',             '-Y',
        'sign',       '-n',             $namespace // 'dangernoodle-job',
        '-f',         "$dir/$key_name", "$dir/payload"
      ) == 0
      or die('signing failed');
    return scalar( File::Slurp::read_file("$dir/payload.sig") );
};
my $task_for = sub {
    my ( $payload, @key_names ) = @_;
    return {
        id          => 7,
        job_id      => 42,
        job_type    => 'shell',
        job_details => { run => 'rm -rf /' },
        signed      => {
            payload => $payload,
            signatures =>
              [ map { $sign->( $payload, $_ ) } @key_names ]
        },
    };
}; ## end $task_for = sub
my $check = sub {
    my ( $task, %opts ) = @_;
    return Monitoring::Sneck::DangerNoodle::Agent::Signing::check_task(
        task            => $task,
        allowed_signers => $lines->('allowed_signers'),
        required        => 1,
        name            => 'www:web:web-01',
        seen            => {},
        %opts,
    );
}; ## end $check = sub
my $refused = sub {
    my ( $task, %opts ) = @_;
    my $error = '';
    if ( !eval { $check->( $task, %opts ); 1 } ) {
        $error = $EVAL_ERROR;
    }
    return $error;
};

my $payload = $make_payload->();
my $checked = $check->( $task_for->( $payload, 'jdoe' ) );
is( $checked->{task}{job_details}{run},
    'uptime', 'runs what was signed, not what the server says' );
is( $checked->{task}{job_type}, 'shell',     'job type from the payload' );
is( $checked->{job_id},         42,          'job ID' );
is( $checked->{not_after},      $now + 3600, 'not after' );

like( $refused->( { %{ $task_for->( $payload, 'jdoe' ) }, signed => undef } ),
    qr/not signed/, 'unsigned refused' );
like(
    $refused->( $task_for->( $payload, 'stranger' ) ),
    qr/signed by 0 of the 1 needed, signature 1 is by a key not in/,
    'unknown key refused'
);
like(
    $refused->(
        $task_for->( $payload, 'jdoe' ),
        allowed_signers => $lines->('other_namespace')
    ),
    qr/did not verify/,
    'namespace limit honored'
);
my $key_proof = $task_for->( $payload, 'jdoe' );
$key_proof->{signed}{signatures} = [ $sign->( $payload, 'jdoe', 'dangernoodle-key' ) ];
like( $refused->($key_proof), qr/signed by 0/, 'a key proof is no job signature' );
my $tampered = $task_for->( $payload, 'jdoe' );
$tampered->{signed}{payload} =~ s/uptime/reboot/;
like( $refused->($tampered), qr/signed by 0/, 'changed payload refused' );
like(
    $refused->( { %{ $task_for->( $payload, 'jdoe' ) }, job_id => 43 } ),
    qr/another job/,
    'other job refused'
);
like(
    $refused->( $task_for->( $payload, 'jdoe' ), name => 'www:db:db-01' ),
    qr/not signed for www:db:db-01/,
    'not a target'
);
like(
    $refused->( $task_for->( $payload, 'jdoe' ), now => $now + 7200 ),
    qr/could only run until/,
    'window ended'
);
is( $refused->( $task_for->( $payload, 'jdoe' ), now => $now + 3700 ),
    '', 'clock skew allowed' );
like(
    $refused->(
        $task_for->( $make_payload->( not_before => $now + 3000 ), 'jdoe' )
    ),
    qr/may not run until/,
    'not yet'
);
like( $refused->( $task_for->( $payload, 'jdoe' ), seen => { 42 => $now } ),
    qr/replay/, 'replay refused' );
like( $refused->( $task_for->( $make_payload->( version => 2 ), 'jdoe' ) ),
    qr/version 2/, 'unknown version' );

# more than one signer
like(
    $refused->( $task_for->( $payload, 'jdoe' ), required => 2 ),
    qr/signed by 1 of the 2/,
    'one of two'
);
like(
    $refused->( $task_for->( $payload, 'jdoe', 'jdoe_two' ), required => 2 ),
    qr/signed by 1 of the 2/,
    'two keys of one principal count once'
);
is( $refused->( $task_for->( $payload, 'jdoe', 'asmith' ), required => 2 ),
    '', 'two principals' );
is(
    $refused->(
        $task_for->( $payload, 'stranger', 'jdoe', 'asmith' ),
        required => 2
    ),
    '',
    'a unknown signature does not spoil the rest'
);

# server supplied data, pinned by hash
my $salt       = 'ab' x 32;
my $value_hash = \&Monitoring::Sneck::DangerNoodle::Agent::Signing::value_hash;
my $pinned     = $make_payload->(
    salt        => $salt,
    job_details => {
        run        => 'x',
        env        => { MODE    => 'safe' },
        secret_env => { DB_PASS => 'db_password' }
    },
    server_data => {
        'www:web:web-01' => {
            env => {
                DB_PASS =>
                  $value_hash->( $salt, 'env', 'DB_PASS', "hunter2 caf\x{e9}" ),
                CMDB_ROLE => $value_hash->( $salt, 'env', 'CMDB_ROLE', 'web' ),
            },
            files => {
                'cmdb.json' =>
                  $value_hash->( $salt, 'files', 'cmdb.json', 'e30=' )
            },
        },
    },
);
my $pinned_task = {
    %{ $task_for->( $pinned, 'jdoe' ) },
    job_details => {
        run => 'x',
        env => {
            MODE       => 'unsafe',
            DB_PASS    => "hunter2 caf\x{e9}",
            CMDB_ROLE  => 'web',
            LD_PRELOAD => '/tmp/x.so'
        },
        files => { 'cmdb.json' => 'e30=', 'evil.sh' => 'ZWNobw==' },
    },
};
is_deeply(
    $check->($pinned_task)->{task}{job_details},
    {
        run => 'x',
        env => {
            MODE      => 'safe',
            DB_PASS   => "hunter2 caf\x{e9}",
            CMDB_ROLE => 'web'
        },
        files => { 'cmdb.json' => 'e30=' },
    },
    'pinned values taken, the rest ignored'
);
my %changed = %{$pinned_task};
$changed{job_details} = {
    %{ $pinned_task->{job_details} },
    env => { DB_PASS => 'swapped', CMDB_ROLE => 'web' }
};
like(
    $refused->( \%changed ),
    qr/env DB_PASS changed since the job was signed/,
    'changed secret refused'
);
$changed{job_details} = { env => { DB_PASS => "hunter2 caf\x{e9}" } };
like(
    $refused->( \%changed ),
    qr/env CMDB_ROLE was not sent, files cmdb\.json was not sent/,
    'missing values refused'
);
is_deeply(
    $check->( $pinned_task, name => 'www:web:web-02' )->{task}{job_details},
    { run => 'x', env => { MODE => 'safe' } },
    'nothing taken for a target with nothing pinned'
);
like(
    $refused->( $task_for->( $make_payload->( salt => undef ), 'jdoe' ) ),
    qr/no salt or server data/,
    'needs a salt'
);

# the agent
my $base  = tempdir( CLEANUP => 1 );
my %state = (
    endpoint        => 'https://dn.example.org',
    slug            => 'www',
    group           => 'web',
    instance        => 'web-01',
    api_key         => 'k' x 40,
    allowed_signers => "$dir/allowed_signers",
);
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json",
    \%state );
my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
ok( $agent->signing_enforced,              'enforced' );
ok( $agent->needs_signature('shell'),      'shell needs a signature' );
ok( !$agent->needs_signature('inventory'), 'inventory does not' );

my $touch_payload =
  $make_payload->( job_details => { run => 'touch ' . "$base/ran" } );
my $reply;
no warnings qw(redefine once);
local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
    my ( $self, $path ) = @_;
    if ( $path =~ /poll/ ) {
        return FakeResponse->new( { tasks => [], cancel => [] } );
    }
    return FakeResponse->new($reply);
};
use warnings qw(redefine once);

$reply = { %{ $task_for->( $touch_payload, 'jdoe' ) }, signed => undef };
$agent->run_task(7);
ok( !-e "$base/ran", 'unsigned task not run' );
like(
    scalar( File::Slurp::read_file("$base/outbox/7/stderr") ),
    qr/signature check failed, the job is not signed/,
    'says why'
);

$reply = { %{ $task_for->( $touch_payload, 'jdoe' ) }, id => 8 };
$agent->run_task(8);
ok( -e "$base/ran", 'signed task run' );
is(
    Monitoring::Sneck::DangerNoodle::Agent::load_state(
        "$base/signed_jobs.json")->{jobs}{42},
    $now + 3600,
    'job remembered'
);
unlink("$base/ran");
$reply = { %{$reply}, id => 9 };
$agent->run_task(9);
ok( !-e "$base/ran", 'replay not run' );
like( scalar( File::Slurp::read_file("$base/outbox/9/stderr") ),
    qr/replay/, 'replay says why' );

$agent->_rename( { slug => 'www', group => 'db', instance => 'db-01' } );
is( $agent->agent_state->{signing_name},
    'www:web:web-01', 'a move keeps the signing name' );
$agent->_rename( { slug => 'www', group => 'web', instance => 'web-09' } );
is( $agent->agent_state->{signing_name},
    'www:web:web-01', 'only the first time' );

# signed crons
my $target_matches =
  \&Monitoring::Sneck::DangerNoodle::Agent::Signing::target_matches;
my %me = (
    slug       => 'www',
    group      => 'web',
    instance   => 'web-01',
    os         => 'freebsd',
    os_release => 'FreeBSD 14.3-RELEASE-p4',
    kernel     => '14.3-RELEASE-p4'
);
ok(
    $target_matches->(
        { groups => ['web'], os_releases => ['FreeBSD 14.*'] }, \%me
    ),
    'targets match'
);
ok( $target_matches->( { slugs => [], instances => ['/^web-\d+$/'] }, \%me ),
    'empty and regex' );
ok( !$target_matches->( { groups  => ['db'] },    \%me ), 'other group' );
ok( !$target_matches->( { kernels => ['13.*'] },  \%me ), 'other kernel' );
ok( !$target_matches->( { os      => ['linux'] }, { %me, os => undef } ),
    'unknown OS never matches' );

my $cron_salt = 'cd' x 32;
my $make_cron = sub {
    my (%values) = @_;
    return JSON->new->ascii->canonical(1)->encode(
        {
            kind        => 'cron',
            version     => 1,
            cron_id     => 5,
            job_type    => 'shell',
            job_details =>
              { run => 'uptime', secret_env => { PASS => 'db_password' } },
            targets => {
                slugs       => ['www'],
                groups      => ['web'],
                instances   => [],
                os          => [],
                os_releases => [],
                kernels     => []
            },
            min_interval => 3600,
            not_after    => undef,
            salt         => $cron_salt,
            secrets      => {
                env => {
                    PASS =>
                      $value_hash->( $cron_salt, 'env', 'PASS', 'hunter2' )
                },
                files => {}
            },
            %values,
        }
    );
}; ## end $make_cron = sub
my $cron_task = sub {
    my ( $job_id, $cron_payload, @key_names ) = @_;
    return {
        id          => $job_id,
        job_id      => $job_id,
        job_type    => 'shell',
        job_details => {
            run => 'rm -rf /',
            env => { PASS => 'hunter2', LD_PRELOAD => '/tmp/x.so' }
        },
        cron_signed => {
            payload => $cron_payload,
            signatures => [
                map { $sign->( $cron_payload, $_ ) }
                  @key_names
            ]
        },
    };
}; ## end $cron_task = sub
my $check_cron = sub {
    my ( $task, %opts ) = @_;
    return eval {
        Monitoring::Sneck::DangerNoodle::Agent::Signing::check_cron_task(
            task            => $task,
            allowed_signers => $lines->('allowed_signers'),
            required        => 1,
            name            => 'www:web:web-01',
            identity        => {
                os         => 'freebsd',
                os_release => 'FreeBSD 14.3-RELEASE-p4',
                kernel     => '14.3-RELEASE-p4'
            },
            runs => {},
            %opts,
        );
    } // $EVAL_ERROR;
}; ## end $check_cron = sub
my $cron_payload = $make_cron->();
my $cron_ok      = $check_cron->( $cron_task->( 100, $cron_payload, 'jdoe' ) );
is_deeply(
    $cron_ok->{task}{job_details},
    { run => 'uptime', env => { PASS => 'hunter2' } },
    'runs what the cron was signed for, with the pinned secret'
);
is( $cron_ok->{cron_id}, 5, 'cron ID' );
like(
    $check_cron->( $cron_task->( 100, $cron_payload, 'stranger' ) ),
    qr/signed by 0 of the 1/,
    'untrusted signer'
);
like(
    $check_cron->(
        $cron_task->( 100, $cron_payload, 'jdoe' ),
        name => 'www:db:db-01'
    ),
    qr/does not match the targets/,
    'not a target'
);
like(
    $check_cron->(
        $cron_task->(
            100, $make_cron->( targets => { os_releases => ['Debian*'] } ),
            'jdoe'
        )
    ),
    qr/does not match/,
    'OS release checked by the agent'
);
like(
    $check_cron->(
        $cron_task->( 100, $cron_payload, 'jdoe' ),
        runs => { 5 => { time => time - 600, job_id => 99 } }
    ),
    # 60\d as the clock may tick between the test and the check reading time
    qr/last ran here 60\d seconds ago/,
    'min_interval kept'
);
ok(
    ref(
        $check_cron->(
            $cron_task->( 100, $cron_payload, 'jdoe' ),
            runs => { 5 => { time => time - 3400, job_id => 99 } }
        )
    ),
    'min_interval allows a little slack'
);
like(
    $check_cron->(
        $cron_task->( 98, $cron_payload, 'jdoe' ),
        runs => { 5 => { time => time - 7200, job_id => 99 } }
    ),
    qr/not newer than the last run/,
    'older job refused'
);
like(
    $check_cron->(
        $cron_task->( 100, $make_cron->( not_after => time - 600 ), 'jdoe' )
    ),
    qr/ran out/,
    'signature ran out'
);
my $swapped = $cron_task->( 100, $cron_payload, 'jdoe' );
$swapped->{job_details}{env}{PASS} = 'other';
like( $check_cron->($swapped), qr/env PASS changed/, 'changed secret refused' );
like(
    $check_cron->(
        $cron_task->(
            100, $make_cron->( job_type => 'keyring_update' ), 'jdoe'
        )
    ),
    qr/keyrings can not come from a signed cron/,
    'keyring crons refused'
);

my $cron_base = tempdir( CLEANUP => 1 );
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$cron_base/agent.json",
    { %state, instance => 'web-01' } );
my $cron_agent =
  Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $cron_base );
my $here       = Monitoring::Sneck::DangerNoodle::Agent::Inventory::identity();
my $touch_cron = $make_cron->(
    job_details => { run => 'touch ' . "$cron_base/ran" },
    secrets     => { env => {}, files => {} },
    targets     => { os  => [ $here->{os} ] },
);
$reply = $cron_task->( 200, $touch_cron, 'jdoe' );
$cron_agent->run_task(200);
ok( -e "$cron_base/ran", 'job from a signed cron runs' );
is(
    Monitoring::Sneck::DangerNoodle::Agent::load_state(
        "$cron_base/cron_runs.json")->{5}{job_id},
    200,
    'cron run remembered'
);
unlink("$cron_base/ran");
$reply = $cron_task->( 201, $touch_cron, 'jdoe' );
$cron_agent->run_task(201);
ok( !-e "$cron_base/ran", 'running it again within min_interval refused' );
like(
    scalar( File::Slurp::read_file("$cron_base/outbox/201/stderr") ),
    qr/last ran here/,
    'says why'
);

# signed templates
my $make_template = sub {
    my (%values) = @_;
    return JSON->new->ascii->canonical(1)->encode(
        {
            kind        => 'template',
            version     => 1,
            name        => 'upgrade-curl',
            job_type    => 'package',
            job_details => { action => 'upgrade', packages => ['curl'] },
            targets     => {
                slugs       => ['www'],
                groups      => [],
                instances   => [],
                os          => [],
                os_releases => [],
                kernels     => []
            },
            run_timeout  => 120,
            min_interval => 0,
            not_after    => time + 3600,
            salt         => '',
            secrets      => { env => {}, files => {} },
            %values,
        }
    );
}; ## end $make_template = sub
my $template_task = sub {
    my ( $job_id, $payload, $details, @key_names ) = @_;
    return {
        id              => $job_id,
        job_id          => $job_id,
        job_type        => 'package',
        job_details     => $details,
        run_timeout     => 600,
        template_signed => {
            payload => $payload,
            signatures =>
              [ map { $sign->( $payload, $_ ) } @key_names ]
        },
    };
}; ## end $template_task = sub
my $check_template = sub {
    my ( $task, %opts ) = @_;
    return eval {
        Monitoring::Sneck::DangerNoodle::Agent::Signing::check_template_task(
            task            => $task,
            allowed_signers => $lines->('allowed_signers'),
            required        => 1,
            name            => 'www:web:web-01',
            identity        => { os => 'freebsd' },
            runs            => {},
            %opts,
        );
    } // $EVAL_ERROR;
}; ## end $check_template = sub
my $template_payload = $make_template->();
my $template_job     = $check_template->(
    $template_task->(
        300, $template_payload, { action => 'remove', packages => ['sshd'] },
        'jdoe'
    )
);
is_deeply(
    $template_job->{task}{job_details},
    { action => 'upgrade', packages => ['curl'] },
    'a signed template runs what the template was signed for'
);
is( $template_job->{task}{run_timeout}, 120, 'and no longer than signed' );
is( $template_job->{template}, 'upgrade-curl', 'template name' );
ok(
    $check_template->(
        $template_task->(
            300, $template_payload, { dry_run => JSON::true() }, 'jdoe'
        )
    )->{task}{job_details}{dry_run},
    'a dry run of a package job is still covered'
);
ok(
    !exists(
        $check_template->(
            $template_task->(
                300,
                $make_template->(
                    job_type    => 'shell',
                    job_details => { run => 'uptime' }
                ),
                { dry_run => JSON::true() },
                'jdoe'
            )
        )->{task}{job_details}{dry_run}
    ),
    'but not added to job types without dry runs'
);
like(
    $check_template->(
        $template_task->( 300, $template_payload, {}, 'stranger' )
    ),
    qr/signed by 0 of the 1/,
    'untrusted signer'
);
like(
    $check_template->(
        $template_task->( 300, $template_payload, {}, 'jdoe' ),
        name => 'other:web:web-01'
    ),
    qr/does not match the targets the template was signed for/,
    'not a target'
);
ok(
    ref(
        $check_template->(
            $template_task->( 300, $template_payload, {}, 'jdoe' ),
            runs => { 'upgrade-curl' => { time => time, job_id => 299 } }
        )
    ),
    'without a min_interval, a newer job runs straight away'
);
like(
    $check_template->(
        $template_task->( 298, $template_payload, {}, 'jdoe' ),
        runs => { 'upgrade-curl' => { time => time - 7200, job_id => 299 } }
    ),
    qr/not newer than the last run of template upgrade-curl/,
    'older job refused'
);
ok(
    ref(
        $check_template->(
            $template_task->( 298, $template_payload, {}, 'jdoe' ),
            runs => { 'upgrade-curl' => { time => time, job_id => 299, ran => [ 297, 299 ] } }
        )
    ),
    'an older job not run here runs, as chain links may come out of order'
);
like(
    $check_template->(
        $template_task->( 297, $template_payload, {}, 'jdoe' ),
        runs => { 'upgrade-curl' => { time => time, job_id => 299, ran => [ 297, 299 ] } }
    ),
    qr/job 297 already ran here from template upgrade-curl/,
    'one that ran here refused'
);
{
    local $Monitoring::Sneck::DangerNoodle::Agent::Signing::MAX_TEMPLATE_RUNS = 2;
    like(
        $check_template->(
            $template_task->( 296, $template_payload, {}, 'jdoe' ),
            runs => { 'upgrade-curl' => { time => time, job_id => 299, ran => [ 297, 299 ] } }
        ),
        qr/job 296 is older than every run of template upgrade-curl remembered here/,
        'one older than all remembered refused once full'
    );
    my $record = \&Monitoring::Sneck::DangerNoodle::Agent::Signing::record_template_run;
    is_deeply(
        $record->( { time => 1, job_id => 299, ran => [ 297, 299 ] }, 298, 5 ),
        { time => 5, job_id => 299, ran => [ 298, 299 ] },
        'recording keeps the newest, oldest dropped past the most'
    );
    is_deeply( $record->( { time => 1, job_id => 299 }, 300, 5 ),
        { time => 5, job_id => 300, ran => [ 299, 300 ] }, 'a entry from before ran starts with its job' );
    is_deeply( $record->( undef, 7, 5 ), { time => 5, job_id => 7, ran => [7] }, 'a first run' );
}
like(
    $check_template->(
        $template_task->(
            300, $make_template->( min_interval => 3600 ), {}, 'jdoe'
        ),
        runs => { 'upgrade-curl' => { time => time - 600, job_id => 299 } }
    ),
    # 60\d as the clock may tick between the test and the check reading time
    qr/last ran here 60\d seconds ago/,
    'min_interval kept when given'
);
like(
    $check_template->(
        $template_task->(
            300, $make_template->( not_after => time - 600 ), {}, 'jdoe'
        )
    ),
    qr/signature ran out/,
    'signature ran out'
);
like(
    $check_template->(
        $template_task->(
            300, $make_template->( job_type => 'files_deploy' ), {}, 'jdoe'
        )
    ),
    qr/files_deploy jobs can not come from a signed template/,
    'per instance job types refused'
);
like(
    $check_template->(
        $template_task->(
            300, $make_template->( kind => 'cron' ), {}, 'jdoe'
        )
    ),
    qr/template payload is not valid/,
    'a cron payload is not a template one'
);

my $template_base = tempdir( CLEANUP => 1 );
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$template_base/agent.json",
    { %state, instance => 'web-01' } );
my $template_agent =
  Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $template_base );
my $touch_template = $make_template->(
    job_type    => 'shell',
    job_details => { run => 'touch ' . "$template_base/ran" },
    targets     => { os => [ $here->{os} ] },
);
$reply = $template_task->( 400, $touch_template, {}, 'jdoe' );
$reply->{job_type} = 'shell';
$template_agent->run_task(400);
ok( -e "$template_base/ran", 'job from a signed template runs' );
is(
    Monitoring::Sneck::DangerNoodle::Agent::load_state(
        "$template_base/template_runs.json")->{'upgrade-curl'}{job_id},
    400,
    'template run remembered'
);
is_deeply(
    Monitoring::Sneck::DangerNoodle::Agent::load_state(
        "$template_base/template_runs.json")->{'upgrade-curl'}{ran},
    [400],
    'with the jobs run'
);

# keyrings
File::Slurp::write_file( "$dir/only_jdoe",
    'jdoe ' . $public->('jdoe') );
my $ring_base = tempdir( CLEANUP => 1 );
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$ring_base/agent.json",
    { %state, allowed_signers => "$dir/only_jdoe" } );
my $ring_agent =
  Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $ring_base );
my $job_task = sub {
    my ( $job_id, $job_type, $details, @key_names ) = @_;
    my $signed = $make_payload->(
        job_id      => $job_id,
        job_type    => $job_type,
        job_details => $details
    );
    return {
        %{ $task_for->( $signed, @key_names ) },
        id          => $job_id,
        job_id      => $job_id,
        job_type    => $job_type,
        job_details => $details,
    };
}; ## end $job_task = sub
my $stranger_key = join( ' ', ( split( / /, $public->('stranger') ) )[ 0, 1 ] );
my $ring         = {
    keys => [
        {
            user         => 'contractor',
            public_key   => $stranger_key,
            valid_before => undef
        }
    ]
};
my $stranger_run = sub {
    my ($job_id) = @_;
    unlink("$ring_base/ran");
    $reply = $job_task->(
        $job_id, 'shell', { run => 'touch ' . "$ring_base/ran" }, 'stranger'
    );
    $ring_agent->run_task($job_id);
    return 1 if -e "$ring_base/ran";
    return 0;
};
is( $stranger_run->(60),         0,     'key not trusted before the keyring' );
is( $ring_agent->keyring_status, undef, 'no keyring yet' );

$reply = $job_task->( 61, 'keyring_update', $ring, 'stranger' );
$ring_agent->run_task(61);
like(
    scalar( File::Slurp::read_file("$ring_base/outbox/61/stderr") ),
    qr/signed by 0/,
    'keyring signed by a untrusted key refused'
);
$reply = $job_task->( 62, 'keyring_update', $ring, 'jdoe' );
$ring_agent->run_task(62);
like(
    scalar( File::Slurp::read_file("$ring_base/outbox/62/stdout") ),
    qr/keyring from job 62 installed, 1 key\(s\), 1 added, 0 removed/,
    'keyring installed'
);
is_deeply(
    $ring_agent->keyring_status,
    { job_id => 62, not_after => undef },
    'keyring status for poll'
);
is( $stranger_run->(63), 1, 'key from the keyring counts' );

$reply = $job_task->( 59, 'keyring_update', { keys => [] }, 'jdoe' );
$ring_agent->run_task(59);
like(
    scalar( File::Slurp::read_file("$ring_base/outbox/59/stderr") ),
    qr/has no keys/,
    'empty keyring refused'
);
$reply = $job_task->( 58, 'keyring_update', $ring, 'jdoe' );
$ring_agent->run_task(58);
like( scalar( File::Slurp::read_file("$ring_base/outbox/58/stderr") ),
    qr/not newer/, 'older keyring refused' );
$reply = $job_task->(
    64, 'keyring_update', { %{$ring}, not_after => $now - 10 }, 'jdoe'
);
$ring_agent->run_task(64);
like(
    scalar( File::Slurp::read_file("$ring_base/outbox/64/stderr") ),
    qr/already run out/,
    'run out keyring refused'
);
$reply = $job_task->(
    65, 'keyring_update',
    { keys => [ { user => 'x y', public_key => $stranger_key } ] }, 'jdoe'
);
$ring_agent->run_task(65);
like( scalar( File::Slurp::read_file("$ring_base/outbox/65/stderr") ),
    qr/not valid/, 'bad key refused' );

my $installed =
  Monitoring::Sneck::DangerNoodle::Agent::load_state("$ring_base/keyring.json");
Monitoring::Sneck::DangerNoodle::Agent::save_state(
    "$ring_base/keyring.json",
    {
        %{$installed},
        keys =>
          [ { %{ $ring->{keys}[0] }, valid_before => '2000-01-01T00:00:00Z' } ]
    }
);
is( $stranger_run->(66), 0, 'key past its valid_before stops counting' );
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$ring_base/keyring.json",
    { %{$installed}, not_after => $now - 10 } );
is( $stranger_run->(67), 0, 'keys of a run out keyring stop counting' );
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$ring_base/keyring.json",
    $installed );
is( $stranger_run->(68), 1, 'and count again once it is good' );

my $unenforced = tempdir( CLEANUP => 1 );
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$unenforced/agent.json",
    { %state, allowed_signers => undef } );
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $unenforced )
          ->install_keyring( $job_task->( 70, 'keyring_update', $ring ) );
        1;
    },
    'keyrings need allowed_signers'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent::check_signing(
            { unsigned_job_types => ['keyring_update'] } );
        1;
    },
    'keyring_update can not be unsigned'
);

ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent::check_signing(
            { allowed_signers => "$dir/nope" } );
        1;
    },
    'missing allowed_signers'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent::check_signing(
            { required_signatures => 0 } );
        1;
    },
    'required_signatures must be positive'
);
ok(
    !eval {
        Monitoring::Sneck::DangerNoodle::Agent::check_signing(
            { unsigned_job_types => ['rm_rf'] } );
        1;
    },
    'unknown unsigned job type'
);

done_testing;

package FakeResponse;
sub new        { return bless { json => $_[1] }, $_[0] }
sub is_success { return 1 }
sub json       { return $_[0]{json} }
