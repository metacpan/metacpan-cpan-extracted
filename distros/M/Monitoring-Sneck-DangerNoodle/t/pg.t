#!perl
#
# Integration tests against a real PostgreSQL database. With
# Test::PostgreSQL and PostgreSQL's server installed, a throwaway one is
# started in a temp dir on a free port and removed after. Otherwise,
# DANGERNOODLE_TEST_PG may be set to a Mojo::Pg connection string for a
# empty database the tests may wipe, which is used instead, such as...
#
#   DANGERNOODLE_TEST_PG=postgresql://dn@127.0.0.1:5432/dangernoodle_test prove -l t/pg.t
#
# Skipped if neither can be had, such as when run as root, which
# PostgreSQL refuses.
#
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use Digest::SHA  ();
use MIME::Base64 ();

# Kept until the end, as the server stops when it goes away.
my $test_pg;
my $pg_uri = $ENV{DANGERNOODLE_TEST_PG};
if ( !defined($pg_uri) ) {
    eval { require Test::PostgreSQL; 1 }
      or plan skip_all =>
      'DANGERNOODLE_TEST_PG not set and Test::PostgreSQL not available';
    $test_pg = Test::PostgreSQL->new(
        base_port => 15432 + int( rand(20000) ),
        dbname    => 'dangernoodle_test'
      )
      or plan skip_all => 'no throwaway PostgreSQL, '
      . ( $Test::PostgreSQL::errstr // 'for no reason given' );
    $pg_uri = $test_pg->uri;
}

eval { require Test::Mojo; 1 } or plan skip_all => 'Test::Mojo not available';

use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Cron;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::SBOM;
use Monitoring::Sneck::DangerNoodle::Waivers;
use Monitoring::Sneck::DangerNoodle::VulnExceptions;
use Monitoring::Sneck::DangerNoodle::Sneck;
use Monitoring::Sneck::DangerNoodle::Daemon;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Migrations;
use Monitoring::Sneck::DangerNoodle::Prune;
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::Export;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::ManagedFiles;
use Monitoring::Sneck::DangerNoodle::RepoJobs;
use Monitoring::Sneck::DangerNoodle::Audit;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::Keys;

my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/dn.yaml" ) or die $OS_ERROR;
print $fh 'base_dir: "'
  . $dir
  . '/base"' . "\n"
  . 'pg: "'
  . $pg_uri . '"' . "\n"
  . 'access_log_dir: "'
  . $dir . '/log"' . "\n"
  . 'secret_key_file: "'
  . $dir
  . '/secrets.key"' . "\n";
close($fh);
mkdir("$dir/log") or die $OS_ERROR;
$ENV{DANGERNOODLE_CONFIG} = "$dir/dn.yaml";

my $dn = Monitoring::Sneck::DangerNoodle->new;
Monitoring::Sneck::DangerNoodle::Migrations->migrate( $dn->pg, 0 );
is( $dn->migrate, Monitoring::Sneck::DangerNoodle::Migrations->latest,
    'migrated' );

# down to 0 leaves nothing behind, and migrating again puts it all back
{
    my $left = sub {
        return $dn->pg->db->query(
            q{SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = current_schema() AND c.relname NOT LIKE 'mojo_migrations%'}
        )->array->[0];
    };
    ok( $left->() > 0, 'tables there' );
    Monitoring::Sneck::DangerNoodle::Migrations->migrate( $dn->pg, 0 );
    is( $left->(), 0, 'down to 0 drops everything' );
    is( $dn->migrate, Monitoring::Sneck::DangerNoodle::Migrations->latest, 'and migrates again' );
}

my $schema = $dn->schema;
my $jobs   = Monitoring::Sneck::DangerNoodle::Jobs->new(
    schema => $schema,
    config => $dn->config
);

# fake JSONUnix context for calling daemon commands directly
{

    package FakeCtx;
    sub new      { my ( $class, %opts ) = @_; return bless {%opts}, $class }
    sub username { return $_[0]{user} }
    sub uid      { return $_[0]{uid} }
    sub groups   { return $_[0]{groups} }
}
my $daemon = Monitoring::Sneck::DangerNoodle::Daemon->new( dn => $dn );
$daemon->{schema}    = $schema;
$daemon->{jobs}      = $jobs;
$daemon->{templates} = Monitoring::Sneck::DangerNoodle::Templates->new(
    schema => $schema,
    config => $dn->config,
    jobs   => $jobs
);
$daemon->{cron} = Monitoring::Sneck::DangerNoodle::Cron->new(
    schema    => $schema,
    config    => $dn->config,
    jobs      => $jobs,
    templates => $daemon->{templates},
);
$daemon->{waivers} = Monitoring::Sneck::DangerNoodle::Waivers->new(
    schema => $schema,
    jobs   => $jobs
);
$daemon->{vuln_exceptions} =
  Monitoring::Sneck::DangerNoodle::VulnExceptions->new(
    schema => $schema,
    jobs   => $jobs
  );
$daemon->{sneck} = Monitoring::Sneck::DangerNoodle::Sneck->new(
    schema => $schema,
    jobs   => $jobs
);
$daemon->{secrets} = Monitoring::Sneck::DangerNoodle::Secrets->new(
    schema => $schema,
    config => $dn->config
);
$daemon->{cmdb} = Monitoring::Sneck::DangerNoodle::CMDB->new(
    schema => $schema,
    config => $dn->config,
    jobs   => $jobs
);
$daemon->{files} = Monitoring::Sneck::DangerNoodle::ManagedFiles->new(
    schema => $schema,
    config => $dn->config
);
$daemon->{repo_jobs} = Monitoring::Sneck::DangerNoodle::RepoJobs->new(
    ( map { $_ => $daemon->{$_} } qw(schema jobs templates cron) ),
    config => $dn->config
);
my @daemon_audit;
$daemon->{audit} = Monitoring::Sneck::DangerNoodle::Audit->new(
    config  => $dn->config,
    process => 'daemon',
    sink    => sub { push( @daemon_audit, $_[0] ) }
);
$daemon->{export} =
  Monitoring::Sneck::DangerNoodle::Export->new( map { $_ => $daemon->{$_} }
      qw(schema templates cron waivers vuln_exceptions secrets) );
my $root = FakeCtx->new( user => 'root', uid => 0, groups => ['wheel'] );
my $ops =
  FakeCtx->new( user => 'jdoe', uid => 1001, groups => [ 'jdoe', 'ops' ] );

sub run_cmd {
    my ( $ctx, $command, $args ) = @_;
    return $daemon->_dispatch( $daemon->commands->{$command},
        { command => $command, args => $args }, $ctx );
}

# basic CRUD and history
run_cmd( $root, 'slug.create',  { name => 'www', description => 'web stuff' } );
run_cmd( $root, 'group.create', { name => 'web' } );
run_cmd( $root, 'group.create', { name => 'dmz' } );
ok( !eval { run_cmd( $root, 'slug.create', { name => 'bad--name' } ); 1 },
    'bad slug name refused' );
run_cmd( $root, 'slug.edit', { name => 'www', description => 'public web' } );
my $history = run_cmd( $root, 'slug.history', { name => 'www' } );
is( scalar( @{ $history->{rows} } ), 2, 'slug history has create and edit' );
is( $history->{rows}[1]{changed_by},       'nss:root',   'history changed_by' );
is( $history->{rows}[1]{new}{description}, 'public web', 'history new row' );

# ACL default deny
ok( !eval { run_cmd( $ops, 'slug.list', {} ); 1 },
    'non-admin denied by default' );
like( $EVAL_ERROR, qr/permission denied/, 'denied message' );
run_cmd( $root, 'acl.create',
    { permission => 'slug.list', nss_groups => ['ops'] } );
is( scalar( @{ run_cmd( $ops, 'slug.list', {} )->{rows} } ),
    1, 'allowed after ACL entry' );

# registration
my $reg =
  run_cmd( $root, 'regkey.create', { groups => ['web'], remaining => 2 } );
ok( length( $reg->{key} ) == 64, 'regkey created' );
ok( !exists( $reg->{row}{key} ), 'regkey hash not returned' );

my $t = Test::Mojo->new('Monitoring::Sneck::DangerNoodle::Web');
my @endpoint_audit;
my $endpoint_audit = Monitoring::Sneck::DangerNoodle::Audit->new(
    config  => $dn->config,
    process => 'endpoint',
    sink    => sub { push( @endpoint_audit, $_[0] ) }
);
$t->app->helper( audit => sub { return $endpoint_audit } );
my $api_key  = 'a' x 40;
my %register = (
    registration_key => $reg->{key},
    slug             => 'www',
    group            => 'web',
    instance         => 'web-01',
    api_key          => $api_key,
    hostname         => 'web-01.example.org',
);
$t->post_ok(
    '/api/v1/register' => json => { %register, registration_key => 'nope' } )
  ->status_is(403);
$t->post_ok( '/api/v1/register' => json => { %register, group => 'dmz' } )
  ->status_is(403);
$t->post_ok( '/api/v1/register' => json => \%register )
  ->status_is(200)
  ->json_is( '/full_name' => 'www:web:web-01' );
$t->post_ok( '/api/v1/register' => json => { %register, reregister => 1 } )
  ->status_is(409);
$t->post_ok( '/api/v1/register' => json =>
      { %register, instance => 'web-02', api_key => 'b' x 40 } )
  ->status_is(200);
$t->post_ok( '/api/v1/register' => json => { %register, instance => 'web-03' } )
  ->status_is(403);
is( $schema->resultset('RegistrationKey')->single->remaining,
    0, 'regkey used up' );

run_cmd( $root, 'instance.edit',
    { name => 'www:web:web-02', groups => ['dmz'] } );
is_deeply(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{group_names},
    ['dmz'],
    'secondary group set'
);
ok( !eval { run_cmd( $root, 'group.delete', { name => 'dmz' } ); 1 },
    'group in use can not be deleted' );

# auth
my %auth = (
    'X-DangerNoodle-Name'    => 'www:web:web-01',
    'X-DangerNoodle-API-Key' => $api_key
);
$t->post_ok(
    '/api/v1/poll' => { %auth, 'X-DangerNoodle-API-Key' => 'wrong' } => json =>
      {} )->status_is(401)
  ->header_exists_not( 'X-DangerNoodle-Name', 'no name back on a failed auth' );
$t->post_ok( '/api/v1/poll' => \%auth => json => { hostname => 'web-01' } )
  ->status_is(200)
  ->header_is( 'X-DangerNoodle-Name' => 'www:web:web-01', 'the name back once authed' )
  ->json_is( '/tasks' => [] );

# boot_time from polls, only moved when off by more than a minute
{
    my $boot_time = sub {
        return $dn->pg->db->query(
q{SELECT extract( epoch FROM boot_time )::bigint FROM instances WHERE name = 'web-01'}
        )->array->[0];
    };
    my $history_count = sub {
        return $dn->pg->db->query(
q{SELECT count(*) FROM instances_history h JOIN instances i ON i.id = h.instance_id WHERE i.name = 'web-01'}
        )->array->[0];
    };
    is( $boot_time->(), undef, 'no boot_time before one is sent' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { boot_time => 1800000000 } )
      ->status_is(200);
    is( $boot_time->(), 1800000000, 'boot_time kept' );
    my $history_before = $history_count->();
    $t->post_ok( '/api/v1/poll' => \%auth => json => { boot_time => 1800000030 } )
      ->status_is(200);
    is( $boot_time->(), 1800000000, 'boot_time within a minute left alone' );
    is( $history_count->(), $history_before, 'and no history for it' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { boot_time => 1800003600 } )
      ->status_is(200);
    is( $boot_time->(), 1800003600, 'boot_time from a reboot kept' );
    is( $history_count->(), $history_before + 1, 'with history' );
    foreach my $bad_boot_time ( 'soon', -5, 0, [1], '1800003600.5' ) {
        $t->post_ok( '/api/v1/poll' => \%auth => json => { boot_time => $bad_boot_time } )
          ->status_is(200);
    }
    is( $boot_time->(), 1800003600, 'bad boot_time ignored' );

    # whether the agent enforces signing, as it says on each poll
    my $signing = sub {
        my $row = run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )->{row};
        return [
            defined( $row->{signing_enforced} ) ? ( $row->{signing_enforced} ? 1 : 0 ) : undef,
            $row->{signing_required}
        ];
    };
    is_deeply( $signing->(), [ undef, undef ], 'signing unknown until the agent says' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { signing => { enforced => 1, required => 2 } } )
      ->status_is(200);
    is_deeply( $signing->(), [ 1, 2 ], 'signing enforced kept' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { signing => { enforced => 0, required => 1 } } )
      ->status_is(200);
    is_deeply( $signing->(), [ 0, 1 ], 'signing not enforced kept' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { signing => { enforced => 'yes', required => 2 } } )
      ->status_is(200);
    is_deeply( $signing->(), [ 0, 1 ], 'bad signing ignored' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { hostname => 'web-01' } )->status_is(200);
    is_deeply( $signing->(), [ 0, 1 ], 'signing kept when not sent' );
    like( run_cmd( $root, 'instance.list', {} )->{rows}[0]{os} // '', qr/\A(?:linux|freebsd|)\z/, 'instance.list has os' );
    like( run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )->{row}{boot_time},
        qr/\A2027-01-1[45]/, 'instance.show has boot_time' );
}

# access log
my $access_log = sub {
    my $path = "$dir/log/"
      . Monitoring::Sneck::DangerNoodle::Web::AccessLog::file_name(time);
    open( my $log_fh, '<', $path ) or return '';
    local $INPUT_RECORD_SEPARATOR;
    return <$log_fh>;
};
like(
    $access_log->(),
    qr{ - - \[[^\]]+\] "POST /api/v1/poll HTTP/1\.1" 401 },
    'failed auth logged without a user'
);
like(
    $access_log->(),
    qr{ - www:web:web-01 \[[^\]]+\] "POST /api/v1/poll HTTP/1\.1" 200 [0-9]+ },
    'poll logged with the instance'
);
unlike( $access_log->(), qr/\Q$api_key\E/, 'API key not logged' );

# job creation and targets
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { job_type => 'shell', job_details => { run => 'x' } } );
        1;
    },
    'targets required'
);
my $job = run_cmd(
    $root,
    'job.create',
    {
        job_type      => 'shell',
        job_details   => { run => 'uptime' },
        group_targets => ['dmz']
    }
);
is( scalar( @{ $job->{tasks} } ), 1, 'secondary group target' );
is( $job->{tasks}[0]{full_name},
    'www:web:web-02', 'secondary group target instance' );

# reboot jobs
{
    my $reboot_job = run_cmd( $root, 'job.create',
        { job_type => 'reboot', job_details => { delay => 5 }, instance_targets => ['web-01'] } );
    is( scalar( @{ $reboot_job->{tasks} } ), 1, 'reboot job created' );
    is_deeply( $schema->resultset('Job')->find( $reboot_job->{row}{id} )->job_details,
        { delay => 5 }, 'reboot job keeps its delay' );
    ok( !eval {
            run_cmd( $root, 'job.create',
                { job_type => 'reboot', job_details => { confirm => 60 }, instance_targets => ['web-01'] } );
            1;
        },
        'reboot job refuses confirm' );
    run_cmd( $root, 'job.cancel', { id => $reboot_job->{row}{id} } );
}

# agent builds and agent_update jobs
{
    require Monitoring::Sneck::DangerNoodle::AgentBuilds;
    my $builds = Monitoring::Sneck::DangerNoodle::AgentBuilds->new(
        schema => $schema,
        config => $dn->config
    );
    $daemon->{agent_builds} = $builds;

    # Stands in for the child, writing the file and finishing the build.
    my $fake_build = sub {
        my ( $id, $content ) = @_;
        my $row = $schema->resultset('AgentBuild')->find($id);
        $builds->command($row);    # makes the dir
        open( my $build_fh, '>', $builds->temp_path($id) ) or die $OS_ERROR;
        print $build_fh $content;
        close($build_fh);
        return $builds->finish(
            id        => $id,
            exit_code => 0,
            stdout    => '{"agent_version":"0.0.1","packed":3,"host_needs":["IO::Socket::SSL"]}' . "\n",
            stderr    => '',
        );
    };

    ok( !eval { run_cmd( $root, 'job.create', { job_type => 'agent_update', job_details => { build => 'latest' }, instance_targets => ['web-01'] } ); 1 },
        'agent_update with no builds refused' );
    like( $EVAL_ERROR, qr/no good agent build/, 'saying there is none' );

    my $first = run_cmd( $root, 'agent_build.create', { note => 'first' } )->{row};
    is( $first->{state}, 'building', 'agent_build.create starts it building' );
    ok( !eval { run_cmd( $root, 'agent_build.create', {} ); 1 }, 'a second build while one builds refused' );
    like( $EVAL_ERROR, qr/still building/, 'saying the first is still building' );
    ok( !eval { run_cmd( $root, 'agent_build.remove', { id => $first->{id} } ); 1 }, 'a building build can not be removed' );
    ok( !eval { run_cmd( $root, 'agent_build.create', { min_perl => 'new' } ); 1 }, 'bad min_perl refused' );

    my $first_row = $fake_build->( $first->{id}, "#!/usr/bin/env perl\nprint qq{one\\n};\n" );
    my $first_sha = Digest::SHA::sha256_hex("#!/usr/bin/env perl\nprint qq{one\\n};\n");
    is( $first_row->state,  'ok',       'finished build is ok' );
    is( $first_row->sha256, $first_sha, 'with the hash of the file' );
    ok( -f $builds->path_for($first_sha),           'kept as its hash' );
    ok( !-e $builds->temp_path( $first->{id} ),     'temp file renamed away' );
    is_deeply( $first_row->host_needs, ['IO::Socket::SSL'], 'host_needs kept' );

    my $same = run_cmd( $root, 'agent_build.create', {} )->{row};
    my $same_row = $fake_build->( $same->{id}, "#!/usr/bin/env perl\nprint qq{one\\n};\n" );
    is( $same_row->state, 'failed', 'a build the same as a kept one fails' );
    like( $same_row->error, qr/same as build \Q$first->{id}\E/, 'naming it' );

    my $broken = run_cmd( $root, 'agent_build.create', {} )->{row};
    my $broken_row = $builds->finish( id => $broken->{id}, exit_code => 1, stdout => '', stderr => "App::FatPacker is needed to build it\n" );
    is( $broken_row->state, 'failed', 'a build exiting non-zero fails' );
    like( $broken_row->error, qr/exited 1: App::FatPacker is needed/, 'with its stderr' );

    my $abandoned = run_cmd( $root, 'agent_build.create', {} )->{row};
    is( $builds->abandon, 1, 'abandon fails a build left building' );
    is( $schema->resultset('AgentBuild')->find( $abandoned->{id} )->state, 'failed', 'it is failed' );

    my $second = run_cmd( $root, 'agent_build.create', {} )->{row};
    my $second_content = "#!/usr/bin/env perl\nprint qq{two\\n};\n";
    my $second_sha = $fake_build->( $second->{id}, $second_content )->sha256;

    my $listed = run_cmd( $root, 'agent_build.list', {} )->{rows};
    is( $listed->[0]{id}, $second->{id}, 'agent_build.list newest first' );
    is( scalar( @{$listed} ), 5, 'listing every build' );

    ok( !eval { run_cmd( $ops, 'agent_build.list', {} ); 1 }, 'agent_build.list needs agent_build.list' );
    ok( !eval { run_cmd( $ops, 'agent_build.create', {} ); 1 }, 'agent_build.create needs agent_build.create' );

    # web-01 has said nothing of being fatpacked, so is left out
    my $dry = run_cmd( $root, 'job.create',
        { job_type => 'agent_update', job_details => { build => 'latest' }, instance_targets => ['web-01'], dry_run => 1 } );
    is_deeply( $dry->{targets},        [],                 'unpacked agent left out' );
    is_deeply( $dry->{agent_unpacked}, ['www:web:web-01'], 'and listed as unpacked' );
    is( $dry->{values}{job_details}{build},   $second->{id}, 'latest is the newest good build' );
    is( $dry->{values}{job_details}{sha256},  $second_sha,   'its hash filled in' );
    is( $dry->{values}{job_details}{confirm}, 70,            'confirm defaults to agent_update_confirm' );

    $dry = run_cmd( $root, 'job.create',
        { job_type => 'agent_update', job_details => { build => $first->{id}, include_unpacked => 1, confirm => 30 }, instance_targets => ['web-01'], dry_run => 1 } );
    is_deeply( $dry->{targets}, ['www:web:web-01'], 'include_unpacked takes unpacked agents' );
    is( $dry->{values}{job_details}{confirm}, 30, 'confirm given kept' );

    ok( !eval { run_cmd( $root, 'job.create', { job_type => 'agent_update', job_details => { build => $first->{id}, confirm_paths => ['/etc/rc.conf'] }, instance_targets => ['web-01'], dry_run => 1 } ); 1 },
        'agent_update refuses confirm_paths' );
    ok( !eval { run_cmd( $root, 'job.create', { job_type => 'agent_update', job_details => { build => $broken->{id} }, instance_targets => ['web-01'], dry_run => 1 } ); 1 },
        'agent_update refuses a failed build' );
    ok( !eval { run_cmd( $root, 'job.create', { job_type => 'agent_update', job_details => { build => $first->{id}, sha256 => $second_sha }, instance_targets => ['web-01'], dry_run => 1 } ); 1 },
        'agent_update refuses a sha256 not of the build' );

    # polls say if it is fatpacked and its hash
    my $instance_row = sub { return $schema->resultset('Instance')->search( { name => 'web-01' } )->first };
    $t->post_ok( '/api/v1/poll' => \%auth => json => { fatpacked => JSON::true(), build_sha256 => $first_sha } )->status_is(200);
    ok( $instance_row->()->agent_fatpacked, 'poll keeps fatpacked' );
    is( $instance_row->()->agent_build_sha256, $first_sha, 'and the build hash' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { fatpacked => JSON::true(), build_sha256 => 'nope' } )->status_is(200);
    is( $instance_row->()->agent_build_sha256, undef, 'a bad build hash is not kept' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { fatpacked => JSON::true(), build_sha256 => $first_sha } )->status_is(200);

    $dry = run_cmd( $root, 'job.create',
        { job_type => 'agent_update', job_details => { build => $first->{id} }, instance_targets => ['web-01'], dry_run => 1 } );
    is_deeply( $dry->{agent_current}, ['www:web:web-01'], 'agent already on the build left out' );

    # ping changes nothing
    my $lastseen = $instance_row->()->lastseen;
    $t->post_ok( '/api/v1/ping' => \%auth )->status_is(200)->json_is( '/ok' => 1 )->json_is( '/full_name' => 'www:web:web-01' );
    is( $instance_row->()->lastseen, $lastseen, 'ping leaves lastseen alone' );
    $t->post_ok( '/api/v1/ping' => { %auth, 'X-DangerNoodle-API-Key' => 'wrong' } )->status_is(401);

    # the build is only handed to a agent with a picked up task for it
    $t->get_ok( '/api/v1/agent_build/' . $second_sha => \%auth )->status_is(404);
    my $update_job = run_cmd( $root, 'job.create',
        { job_type => 'agent_update', job_details => { build => 'latest' }, instance_targets => ['web-01'] } );
    is( scalar( @{ $update_job->{tasks} } ), 1, 'agent_update job created' );
    ok( !eval { run_cmd( $root, 'agent_build.remove', { id => $second->{id} } ); 1 }, 'a build a unfinished job hands out can not be removed' );
    like( $EVAL_ERROR, qr/used by unfinished jobs: \Q$update_job->{row}{id}\E/, 'naming the job' );
    is_deeply( run_cmd( $root, 'agent_build.show', { id => $second->{id} } )->{row}{jobs}, [ $update_job->{row}{id} ], 'agent_build.show lists the job' );
    $t->get_ok( '/api/v1/agent_build/' . $second_sha => \%auth )->status_is(404);
    $t->post_ok( "/api/v1/task/$update_job->{tasks}[0]{id}/pickup" => \%auth )->status_is(200)
      ->json_is( '/job_details/sha256' => $second_sha )
      ->json_is( '/job_details/confirm' => 70 );
    $t->get_ok( '/api/v1/agent_build/' . $first_sha => \%auth )->status_is( 404, 'not a build its task hands out' );
    $t->get_ok( '/api/v1/agent_build/' . $second_sha => \%auth )->status_is(200)->content_is($second_content);
    $t->get_ok( '/api/v1/agent_build/' . $second_sha => { %auth, 'X-DangerNoodle-API-Key' => 'wrong' } )->status_is(401);
    run_cmd( $root, 'job.cancel', { id => $update_job->{row}{id} } );
    $schema->resultset('Task')->find( $update_job->{tasks}[0]{id} )->update( { state => 'canceled' } );

    is( run_cmd( $root, 'agent_build.remove', { id => $first->{id} } )->{removed}, $first->{id}, 'agent_build.remove' );
    ok( !-e $builds->path_for($first_sha), 'its file is gone' );
    $t->post_ok( '/api/v1/poll' => \%auth => json => { fatpacked => JSON::false() } )->status_is(200);
}
$job = run_cmd(
    $root,
    'job.create',
    {
        job_type                   => 'shell',
        job_details                => { run => 'uptime' },
        group_targets              => ['dmz'],
        group_targets_primary_only => 1
    }
);
is( $job->{row}{state}, 'no_targets', 'primary only gives no targets' );

ok(
    !eval {
        run_cmd(
            $ops,
            'job.create',
            {
                job_type     => 'shell',
                job_details  => { run => 'x' },
                slug_targets => ['www']
            }
        );
        1;
    },
    'job.create denied'
);
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'job.create.shell',
        nss_groups => ['ops'],
        instances  => ['web-01']
    }
);
ok(
    !eval {
        run_cmd(
            $ops,
            'job.create',
            {
                job_type     => 'shell',
                job_details  => { run => 'x' },
                slug_targets => ['www']
            }
        );
        1;
    },
    'job.create denied for out of scope instance'
);
like( $EVAL_ERROR, qr/web-02/, 'refused instance named' );

# dry runs
my $jobs_before = $schema->resultset('Job')->count;
my $dry         = run_cmd(
    $ops,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'x' },
        slug_targets => ['www'],
        dry_run      => 1
    }
);
is( $dry->{dry_run}, 1, 'dry run flagged' );
is_deeply(
    $dry->{targets},
    [ 'www:web:web-01', 'www:web:web-02' ],
    'dry run targets'
);
is_deeply( $dry->{refused}, ['www:web:web-02'],
    'dry run lists what the ACL would refuse' );
is_deeply( $dry->{values}{slug_targets}, ['www'], 'dry run values' );
is( $schema->resultset('Job')->count, $jobs_before, 'dry run creates nothing' );
$dry = run_cmd(
    $root,
    'job.create',
    {
        job_type    => 'shell',
        job_details => { run => 'x' },
        os_targets  => ['nope'],
        dry_run     => 1
    }
);
is_deeply( $dry->{targets}, [], 'dry run matching nothing' );
ok(
    !eval {
        run_cmd(
            $root,
            'job.create',
            {
                job_type     => 'shell',
                job_details  => {},
                slug_targets => ['www'],
                dry_run      => 1
            }
        );
        1;
    },
    'dry run checks the details'
);
ok(
    !eval {
        run_cmd(
            $root,
            'job.create',
            {
                job_type     => 'sneck_fetch',
                slug_targets => ['www'],
                start        => 'whenever',
                dry_run      => 1
            }
        );
        1;
    },
    'dry run checks times'
);
like( $EVAL_ERROR, qr/"start" is not a valid time/, 'bad time named' );
ok(
    !eval {
        run_cmd(
            $ops,
            'job.create',
            {
                job_type     => 'ansible',
                job_details  => { yaml => 'x' },
                slug_targets => ['www'],
                dry_run      => 1
            }
        );
        1;
    },
    'dry run needs the job.create permission'
);
is( $schema->resultset('Job')->count, $jobs_before, 'still nothing created' );
$job = run_cmd(
    $ops,
    'job.create',
    {
        job_type         => 'shell',
        job_details      => { run => 'echo hi' },
        instance_targets => ['web-01']
    }
);
is( $job->{row}{created_by}, 'nss:jdoe', 'created_by' );
my $job_id  = $job->{row}{id};
my $task_id = $job->{tasks}[0]{id};

# poll, pickup, start, finish
$t->post_ok( '/api/v1/poll' => \%auth => json => {} )
  ->status_is(200)
  ->json_is( '/tasks/0/id' => $task_id );
$t->post_ok( "/api/v1/task/$task_id/pickup" => \%auth )
  ->status_is(200)
  ->json_is( '/job_details/run' => 'echo hi' )
  ->json_is( '/run_timeout'     => 3600 );
$t->post_ok( "/api/v1/task/$task_id/pickup" => \%auth )->status_is(409);
is( $schema->resultset('Job')->find($job_id)->state,
    'in_progress', 'job in progress' );
$t->post_ok(
    "/api/v1/task/$task_id/start" => \%auth => json => { start_time => time } )
  ->status_is(200);
$t->post_ok(
    "/api/v1/task/$task_id/finish" => \%auth => form => {
        state      => 'ok',
        exit       => 0,
        start_time => time - 1,
        end_time   => time,
        stdout     => { content => "hi\n", filename => 'stdout' },
        stderr     => { content => '',     filename => 'stderr' },
        combined   => { content => "hi\n", filename => 'combined' },
    }
)->status_is(200);
my $job_row = $schema->resultset('Job')->find($job_id);
is( $job_row->state,          'done', 'job done' );
is( $job_row->ok_tasks,       1,      'ok count' );
is( $job_row->pickedup_tasks, 0,      'picked up count back to 0' );
my $task_row = $schema->resultset('Task')->find($task_id);
is( $task_row->stdout_size, 3, 'stdout size' );
ok( defined( $task_row->notify_time ),                    'notify_time set' );
ok( -f $dn->results_dir( $job_id, $task_id ) . '/stdout', 'stdout saved' );

ok( !eval { run_cmd( $ops, 'task.output', { id => $task_id } ); 1 },
    'output denied' );
run_cmd( $root, 'acl.create',
    { permission => 'job.results', nss_users => ['jdoe'] } );
is(
    MIME::Base64::decode_base64(
        run_cmd( $ops, 'task.output', { id => $task_id, stream => 'stdout' } )
          ->{data}
    ),
    "hi\n", 'output'
);

my $job_history = run_cmd( $root, 'job.history', { id => $job_id } );
ok(
    scalar( @{ $job_history->{rows} } ) <= 4,
    'count only changes not in job history'
);
is(
    scalar( @{ run_cmd( $root, 'task.history', { id => $task_id } )->{rows} } ),
    4,
    'task history has create, pickup, start, and finish'
);

ok( !eval { run_cmd( $ops, 'task.show', { id => $task_id } ); 1 },
    'task show denied' );
my $task_show = run_cmd( $root, 'task.show', { id => $task_id } );
is( $task_show->{row}{id},          $task_id, 'task show row' );
is( $task_show->{row}{stdout_size}, 3,        'task show stdout size' );
is( $task_show->{job}{id},          $job_id,  'task show job' );
ok( defined( $task_show->{row}{waited} ) && defined( $task_show->{row}{ran} ),
    'task show durations' );

my $task_ids = sub {
    return [ map { $_->{id} } @{ run_cmd(@_)->{rows} } ];
};
ok( !eval { run_cmd( $ops, 'task.list', {} ); 1 }, 'task list denied' );
my $listed = run_cmd( $root, 'task.list', { job_id => $job_id } );
is_deeply( [ map { $_->{id} } @{ $listed->{rows} } ],
    [$task_id], 'task list by job' );
is( $listed->{rows}[0]{full_name}, 'www:web:web-01', 'task list full name' );
is( $listed->{rows}[0]{job}{id},   $job_id,          'task list job' );
ok( defined( $listed->{rows}[0]{ran} ), 'task list ran' );
is_deeply(
    $task_ids->( $root, 'task.list', { job_id => $job_id, states => ['ok'] } ),
    [$task_id],
    'task list by state'
);
is_deeply(
    $task_ids->( $root, 'task.list', { job_id => $job_id, failed => 1 } ),
    [], 'task list failed' );
is_deeply(
    $task_ids->(
        $root, 'task.list',
        { job_id => $job_id, job_type => 'sneck_fetch' }
    ),
    [],
    'task list by job type'
);
is_deeply(
    $task_ids->(
        $root, 'task.list', { job_id => $job_id, instances => ['web-02'] }
    ),
    [],
    'task list by instance'
);
is( $task_ids->( $root, 'task.list', { limit => 1 } )->[0],
    $task_id, 'task list newest first' );
my $task_scoped = run_cmd(
    $root,
    'acl.create',
    {
        permission => 'job.list',
        nss_users  => ['jdoe'],
        instances  => ['web-02']
    }
);
is_deeply( $task_ids->( $ops, 'task.list', { job_id => $job_id } ),
    [], 'task list limited by ACL' );
ok( !eval { run_cmd( $ops, 'task.show', { id => $task_id } ); 1 },
    'task show denied out of scope' );
run_cmd( $root, 'acl.edit',
    { id => $task_scoped->{row}{id}, instances => ['web-01'] } );
is_deeply( $task_ids->( $ops, 'task.list', { job_id => $job_id } ),
    [$task_id], 'task list in scope' );
run_cmd( $root, 'acl.delete', { id => $task_scoped->{row}{id} } );

# cancel
$job = run_cmd( $root, 'job.create',
    { job_type => 'sneck_fetch', slug_targets => ['www'] } );
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/pickup" => \%auth )
  ->status_is(200);
is( run_cmd( $root, 'job.cancel', { id => $job->{row}{id} } )->{canceled},
    1, 'pending task canceled' );
$t->post_ok( '/api/v1/poll' => \%auth => json => {} )
  ->json_is( '/cancel' => [ $job->{tasks}[0]{id} ] );
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/finish" => \%auth => form =>
      { state => 'canceled' } )->status_is(200);
is( $schema->resultset('Job')->find( $job->{row}{id} )->state,
    'done', 'canceled job done' );

# sweeper
$job = run_cmd( $root, 'job.create',
    { job_type => 'sneck_fetch', slug_targets => ['www'], pickup_timeout => 1 }
);
$schema->resultset('Task')->search( { job_id => $job->{row}{id} } )->update(
    {
        ctime       => \q{now() - interval '1 hour'},
        released_at => \q{now() - interval '1 hour'}
    }
);
my $swept = $jobs->sweep;
is( $swept->{pickup_timed_out}, 2, 'pickup timed out' );
is( $schema->resultset('Job')->find( $job->{row}{id} )->pickup_timedout_tasks,
    2, 'pickup timed out count' );

$job = run_cmd(
    $root,
    'job.create',
    {
        job_type         => 'sneck_fetch',
        instance_targets => ['web-01'],
        run_timeout      => 1
    }
);
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/pickup" => \%auth )
  ->status_is(200);
$schema->resultset('Task')
  ->search( { job_id      => $job->{row}{id} } )
  ->update( { pickup_time => \q{now() - interval '2 hour'} } );
is( $jobs->sweep->{lost}, 1, 'lost' );
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/finish" => \%auth => form =>
      { state => 'ok', exit => 0 } )->status_is(200);

# api key rotation
$job = run_cmd( $root, 'job.create',
    { job_type => 'api_key_update', instance_targets => ['web-01'] } );
my $new_key = 'c' x 40;
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/pickup" => \%auth )
  ->status_is(200);
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/finish" => \%auth => form =>
      { state => 'ok', exit => 0, new_api_key => $new_key } )->status_is(200);
$t->post_ok( '/api/v1/poll' => \%auth => json => {} )
  ->status_is( 200, 'old key works until new is used' );
$t->post_ok(
    '/api/v1/poll' => { %auth, 'X-DangerNoodle-API-Key' => $new_key } =>
      json => {} )->status_is( 200, 'new key works' )
  ->header_is( 'X-DangerNoodle-Name' => 'www:web:web-01', 'the name back with the new key' );
$t->post_ok( '/api/v1/poll' => \%auth => json => {} )
  ->status_is( 401, 'old key retired' );
my $instance_history =
  run_cmd( $root, 'instance.history', { name => 'www:web:web-01' } );
ok(
    !grep( { exists( $_->{new}{api_key} ) }
        grep { $_->{new} } @{ $instance_history->{rows} } ),
    'api_key stripped from history'
);

# inventory
my %auth_new = (
    'X-DangerNoodle-Name'    => 'www:web:web-01',
    'X-DangerNoodle-API-Key' => $new_key
);
my %report = (
    format_version => 1,
    system         => {
        os            => 'linux',
        hostname      => 'web-01',
        system_serial  => 'SYS123',
        system_vendor  => 'Default string',
        mac            => 'apparmor',
        mac_mode       => 'enforcing',
        mac_profiles   => 12,
        swap_encrypted => JSON::false()
    },
    cpus => [
        {
            package_id => 0,
            model      => 'Some CPU',
            cores      => 4,
            threads    => 8,
            microcode  => '0xf4'
        }
    ],
    cpu_vulnerabilities => [
        { name => 'meltdown', state => 'mitigated', status => 'Mitigation: PTI' }
    ],
    usb_devices => [
        {
            name       => '1-1',
            port_path  => '1-1',
            vendor_id  => '0x046d',
            product_id => 'c52b'
        },
        {
            name       => '1-2',
            port_path  => '1-2',
            vendor_id  => '0781',
            product_id => '5583',
            serial     => 'USBSERIAL'
        },
    ],
    block_devices => [
        {
            name       => 'sda',
            serial     => 'DISK1',
            wwn        => '0x5000c500a1b2c3d4',
            size       => 1000204886016,
            encrypted  => JSON::true(),
            encryption => 'luks2'
        }
    ],
    network_interfaces => [
        {
            name  => 'eth0',
            kind  => 'physical',
            mac   => '00:1B:21:AA:BB:CC',
            speed => 1000,
            raw   => { duplex => 'full' }
        }
    ],
);
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%report )
  ->status_is(200)
  ->json_is( '/changes/usb_devices/added' => 2 )
  ->json_is( '/changes/system/added'      => 1 );
$t->post_ok(
    '/api/v1/inventory' => \%auth_new => json => { format_version => 9 } )
  ->status_is(400);

my $show = run_cmd( $root, 'inventory.show', { name => 'www:web:web-01' } );
is( $show->{system}{system_serial}, 'SYS123', 'system serial stored' );
is( $show->{system}{system_vendor}, undef,    'placeholder stored as null' );
is( scalar( @{ $show->{usb_devices} } ), 2,   'usb devices stored' );
is( $show->{network_interfaces}[0]{mac}, '00:1b:21:aa:bb:cc',
    'mac normalized' );
is( $show->{network_interfaces}[0]{kind},  'physical', 'interface kind' );
is( $show->{cpus}[0]{microcode},           'f4',       'microcode stored as hex' );
is( $show->{system}{mac},                  'apparmor', 'mac stored' );
is( $show->{system}{mac_profiles},         12,         'mac_profiles stored' );
is( $show->{system}{swap_encrypted},       0,          'swap_encrypted stored' );
is( $show->{block_devices}[0]{encryption}, 'luks2',    'disk encryption stored' );
is( $show->{cpu_vulnerabilities}[0]{name}, 'meltdown', 'cpu vulnerability stored' );
is( $show->{cpu_vulnerabilities}[0]{state}, 'mitigated', 'with its state' );

my $history_count = sub {
    return scalar(
        @{
            run_cmd(
                $root, 'inventory.history',
                { name => 'www:web:web-01', @_ }
            )->{rows}
        }
    );
};
my $before = $history_count->();
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%report )
  ->status_is(200)
  ->json_is( '/changes/usb_devices/unchanged'        => 2 )
  ->json_is( '/changes/system/changed'               => 0 )
  ->json_is( '/changes/network_interfaces/unchanged' => 1 );
is( $history_count->(), $before, 'unchanged report adds no history' );

# a USB device goes away and the disk firmware changes
my %changed = %report;
$changed{usb_devices} = [ $report{usb_devices}[0] ];
$changed{block_devices} =
  [ { %{ $report{block_devices}[0] }, firmware => 'SN05' } ];
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%changed )
  ->status_is(200)
  ->json_is( '/changes/usb_devices/removed'   => 1 )
  ->json_is( '/changes/block_devices/changed' => 1 );
$show = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'usb_devices' } );
is( scalar( @{ $show->{usb_devices} } ), 1, 'removed device hidden' );
$show = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'usb_devices', removed => 1 } );
my ($gone) = grep { !$_->{present} } @{ $show->{usb_devices} };
ok( defined( $gone->{removed_at} ), 'removed device kept with removed_at' );
ok( !exists( $show->{system} ),     'type limits show' );

$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%report )
  ->status_is(200)
  ->json_is( '/changes/usb_devices/changed' => 1 );
$show = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'usb_devices' } );
is( scalar( @{ $show->{usb_devices} } ), 2, 'device back' );
is( scalar( grep { !defined( $_->{removed_at} ) } @{ $show->{usb_devices} } ),
    2, 'removed_at cleared' );

my $usb_history = run_cmd( $root, 'inventory.history',
    { name => 'www:web:web-01', type => 'usb_devices' } );
is( scalar( @{ $usb_history->{rows} } ),
    4, 'usb history has 2 creates, a removal, and a return' );
is( $usb_history->{rows}[0]{type}, 'usb_devices', 'history type' );

# skipped sections are left alone
$t->post_ok( '/api/v1/inventory' => \%auth_new => json =>
      { %report, usb_devices => [], skipped => ['usb_devices'] } )
  ->status_is(200);
is(
    scalar(
        @{
            run_cmd( $root, 'inventory.show',
                { name => 'www:web:web-01', type => 'usb_devices' } )
              ->{usb_devices}
        }
    ),
    2,
    'skipped section untouched'
);
is(
    $dn->pg->db->query(
        q{SELECT s.skipped::text FROM invarea_system s JOIN instances i ON i.id = s.instance_id WHERE i.name = ?},
        'web-01' )->array->[0],
    '["usb_devices"]',
    'the skipped sections are kept'
);

# the inventory as of a past time, rebuilt from the history
{
    my $db   = $dn->pg->db;
    my $list = sub {
        my (%extra) = @_;
        return [
            sort map { $_->{key} . '=' . ( $_->{product} // '' ) }
              @{ run_cmd( $root, 'inventory.list', { type => 'usb_devices', instances => ['web-01'], %extra } )->{rows} }
        ];
    };
    my $now    = $list->();
    my $before = $db->query('SELECT clock_timestamp()::text')->array->[0];
    is_deeply( $list->( as_of => $before ), $now, 'as of now is as it is' );
    my $products = $db->query(
        q{SELECT id, product FROM invarea_usb_devices
            WHERE instance_id = ( SELECT id FROM instances WHERE name = 'web-01' )}
    )->hashes;
    $db->query(
        q{UPDATE invarea_usb_devices SET product = 'Changed Later'
            WHERE instance_id = ( SELECT id FROM instances WHERE name = 'web-01' ) AND present}
    );
    ok( grep( { /=Changed Later\z/ } @{ $list->() } ), 'changed now' );
    is_deeply( $list->( as_of => $before ), $now, 'but as it was before the change' );
    is_deeply(
        $list->( as_of => $before, where => ['product=Changed*'] ),
        [], '--where filters the rows as they were'
    );
    my $before_add = $db->query('SELECT clock_timestamp()::text')->array->[0];
    $db->query(
        q{INSERT INTO invarea_usb_devices (instance_id, key, product)
            VALUES ( ( SELECT id FROM instances WHERE name = 'web-01' ), 'later-added', 'New' )}
    );
    ok( !grep( { /\Alater-added=/ } @{ $list->( as_of => $before_add ) } ), 'a row added after is not there' );
    $db->query(q{DELETE FROM invarea_usb_devices WHERE key = 'later-added'});
    $db->query( 'UPDATE invarea_usb_devices SET product = ? WHERE id = ?', $_->{product}, $_->{id} )
      foreach @{$products};
    ok( !eval { run_cmd( $root, 'inventory.list', { type => 'usb_devices', as_of => 'tomorrow' } ); 1 },
        'a time to come refused' );
    ok( !eval { run_cmd( $root, 'inventory.list', { type => 'usb_devices', as_of => '2001-01-01' } ); 1 },
        'one further back than the history is kept refused' );
    like( $EVAL_ERROR, qr/further back than the history is kept, 365 days/, 'saying so' );
    ok( !eval { run_cmd( $root, 'inventory.list', { type => 'usb_devices', as_of => 'not a time' } ); 1 },
        'not a time refused' );
    is_deeply(
        [ map { $_->{hostname} } @{ run_cmd( $root, 'inventory.list', { type => 'system', instances => ['web-01'], as_of => $before } )->{rows} } ],
        [ map { $_->{hostname} } @{ run_cmd( $root, 'inventory.list', { type => 'system', instances => ['web-01'] } )->{rows} } ],
        'the system type too'
    );
}

# find and list with the ACL
my $found = run_cmd( $root, 'inventory.find', { value => 'usbserial' } );
is( scalar( @{ $found->{rows} } ), 1, 'find is case insensitive' );
is( $found->{rows}[0]{full_name},  'www:web:web-01', 'find full name' );
is_deeply( $found->{rows}[0]{matched}, ['serial'], 'find matched field' );
is(
    scalar(
        @{
            run_cmd(
                $root, 'inventory.find', { value => '00:1b:21:aa:bb:cc' }
            )->{rows}
        }
    ),
    1,
    'find mac'
);
is(
    scalar(
        @{ run_cmd( $root, 'inventory.find', { value => 'sys123' } )->{rows} }
    ),
    1,
    'find system serial'
);

# virtualization, addresses, and storage
my %more = (
    %report,
    system => {
        %{ $report{system} },
        virtualization_type => 'vm',
        virtualization      => 'kvm',
        boot_time           => 1761300000,
        machine_id          => '0f3c9a1e5b7d4c2a8e6f1b3d5a7c9e0f',
        swap_total          => 2147483648,
    },
    ip_addresses => [
        {
            interface     => 'eth0',
            address       => '192.0.2.10',
            prefix_length => 24,
            family        => 'inet'
        },
        {
            interface     => 'br0',
            address       => '2001:DB8::10',
            prefix_length => 64,
            family        => 'inet6'
        },
    ],
    partitions => [
        {
            name   => 'sda1',
            disk   => 'sda',
            scheme => 'gpt',
            number => 1,
            size   => 536870912,
            uuid   => '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5b'
        }
    ],
    filesystems => [
        {
            mountpoint => '/',
            source     => '/dev/md0',
            fstype     => 'ext4',
            size       => 1000000000,
            read_only  => 0
        }
    ],
    storage_controllers => [
        {
            name        => 'host3',
            pci_address => '0000:03:00.0',
            driver      => 'qla2xxx',
            kind        => 'fc',
            wwpn        => '0x21000024ff123456',
            wwnn        => '0x20000024ff123456'
        }
    ],
    block_devices =>
      [ { %{ $report{block_devices}[0] }, controller => '0000:03:00.0' } ],
    oslvms => [
        {
            name         => 'cache',
            kind         => 'docker',
            image        => 'redis:7',
            image_digest => 'sha256:' . ( 'b' x 64 ),
            ip_addresses => '172.17.0.2,fd00::2',
            managed_by   => 'compose:web',
            running      => 1
        }
    ],
    virtual_machines => [
        {
            name          => 'db1',
            kind          => 'libvirt',
            hypervisor    => 'kvm',
            uuid          => '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5c',
            mac_addresses => '52:54:00:aa:bb:cc,52:54:00:aa:bb:cd',
            running       => 0
        }
    ],
    storage_pools => [
        {
            name    => 'md0',
            kind    => 'mdraid',
            level   => 'raid1',
            members => 'sda2,sdb2',
            uuid    => 'a1b2c3d4:e5f60718:293a4b5c:6d7e8f90'
        }
    ],
);
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%more )
  ->status_is(200)
  ->json_is( '/changes/ip_addresses/added'        => 2 )
  ->json_is( '/changes/partitions/added'          => 1 )
  ->json_is( '/changes/filesystems/added'         => 1 )
  ->json_is( '/changes/storage_pools/added'       => 1 )
  ->json_is( '/changes/storage_controllers/added' => 1 )
  ->json_is( '/changes/oslvms/added'              => 1 )
  ->json_is( '/changes/virtual_machines/added'    => 1 )
  ->json_is( '/changes/block_devices/changed'     => 1 )
  ->json_is( '/changes/system/changed'            => 1 );
$show = run_cmd( $root, 'inventory.show', { name => 'www:web:web-01' } );
is( $show->{system}{virtualization}, 'kvm',      'virtualization stored' );
is( $show->{system}{boot_time},      1761300000, 'boot_time stored' );
is_deeply(
    [ map { $_->{address} } @{ $show->{ip_addresses} } ],
    [ '192.0.2.10', '2001:db8::10' ],
    'ip addresses'
);
is( $show->{storage_pools}[0]{key},        'storage_pools|mdraid|md0',   'pool key' );
is( $show->{block_devices}[0]{controller}, '0000:03:00.0', 'disk controller' );
my $wwpn_found =
  run_cmd( $root, 'inventory.find', { value => '21:00:00:24:FF:12:34:56' } );
is_deeply( [ map { $_->{type} } @{ $wwpn_found->{rows} } ],
    ['storage_controllers'], 'find wwpn with colons' );
is_deeply( $wwpn_found->{rows}[0]{matched},
    ['wwpn'], 'find wwpn matched field' );
my $oslvm_found = run_cmd( $root, 'inventory.find', { value => 'FD00::2' } );
is_deeply( [ map { $_->{type} } @{ $oslvm_found->{rows} } ],
    ['oslvms'], 'find a OSLVM by one of its IPs' );
is_deeply( $oslvm_found->{rows}[0]{matched},
    ['ip_addresses'], 'find OSLVM matched field' );
is(
    scalar(
        @{
            run_cmd( $root, 'inventory.find', { value => '172.17.0' } )->{rows}
        }
    ),
    0,
    'list items match whole'
);
is_deeply(
    [
        map { $_->{type} } @{
            run_cmd(
                $root, 'inventory.find', { value => '52:54:00:aa:bb:cd' }
            )->{rows}
        }
    ],
    ['virtual_machines'],
    'find a VM by MAC'
);

# where things run, see WHERE THINGS RUN in Monitoring::Sneck::DangerNoodle::Inventory
{
    my $web01 = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $guest = $schema->resultset('Instance')->create(
        { name => 'db1', slug_id => $web01->slug_id, group_id => $web01->group_id, api_key => 'c' x 40 } );
    my $inventory    = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
    my $guest_system = sub {
        return {
            format_version     => 1,
            system             => { os => 'linux', hostname => 'db1', system_uuid => $_[0] },
            network_interfaces => $_[1] // [],
        };
    };
    is( run_cmd( $root, 'instance.show', { name => 'www:web:db1' } )->{row}{runs_on},
        undef, 'not linked before any inventory' );
    $inventory->apply( $guest->id, $guest_system->('6F1C2B3A-4D5E-4F60-8A9B-0C1D2E3F4A5C'), 'test' );
    is_deeply( $inventory->link_hosts( $guest->id ), { $guest->id => $web01->id }, 'guest linked by UUID' );
    my $shown = run_cmd( $root, 'instance.show', { name => 'www:web:db1' } )->{row};
    is( $shown->{runs_on},         'www:web:web-01', 'runs_on' );
    is( $shown->{host_kind},       'libvirt',        'host_kind' );
    is( $shown->{host_guest_name}, 'db1',            'host_guest_name' );
    is_deeply( run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )->{row}{guests},
        ['www:web:db1'], 'the host lists its guest' );
    my $by_host = run_cmd( $root, 'instance.list', { hosts => ['www:web:web-01'] } )->{rows};
    is_deeply( [ map { $_->{full_name} } @{$by_host} ], ['www:web:db1'], 'instance.list by host' );
    my $counts = run_cmd( $root, 'extend', {} )->{instances};
    is( $counts->{guests}, 1, 'extend counts guests' );
    is( $counts->{hosts},  1, 'extend counts hosts' );
    my $dry = run_cmd( $root, 'job.create',
        { job_type => 'reboot', job_details => { delay => 5 }, instance_targets => ['web-01'], dry_run => 1 } );
    is_deeply(
        $dry->{hosting},
        [ { full_name => 'www:web:web-01', guests => ['www:web:db1'] } ],
        'a reboot dry run says which guests go down'
    );
    my $shell_dry = run_cmd( $root, 'job.create',
        { job_type => 'shell', job_details => { run => 'uptime' }, instance_targets => ['web-01'], dry_run => 1 } );
    is_deeply( $shell_dry->{hosting}, [], 'a shell dry run does not' );

    # a MAC links it too, and nothing matching unlinks it
    $inventory->apply( $guest->id,
        $guest_system->( '11111111-2222-4333-8444-555555555555', [ { name => 'eth0', mac => '52:54:00:AA:BB:CD' } ] ),
        'test' );
    is_deeply( $inventory->link_hosts( $guest->id ), {}, 'still linked, by MAC' );
    $inventory->apply( $guest->id, $guest_system->('11111111-2222-4333-8444-555555555555'), 'test' );
    is_deeply( $inventory->link_hosts( $guest->id ), { $guest->id => undef }, 'unlinked once nothing matches' );
    is( run_cmd( $root, 'instance.show', { name => 'www:web:db1' } )->{row}{runs_on}, undef, 'runs_on cleared' );

    # the host side finds its guests too
    $inventory->apply( $guest->id, $guest_system->('6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5c'), 'test' );
    is_deeply( $inventory->link_hosts( $web01->id ), { $guest->id => $web01->id }, 'linking from the host' );
    run_cmd( $root, 'instance.delete', { name => 'www:web:db1' } );
    is_deeply( run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )->{row}{guests}, [], 'guest gone' );
}

# clones, see CLONES in Monitoring::Sneck::DangerNoodle::Inventory
{
    my $web01     = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
    my %made;
    foreach my $name (qw(clone-a clone-b clone-jail clone-c)) {
        $made{$name} = $schema->resultset('Instance')->create(
            {
                name     => $name,
                slug_id  => $web01->slug_id,
                group_id => $web01->group_id,
                api_key  => substr( Digest::SHA::sha1_hex($name), 0, 40 )
            }
        );
    }
    my $report = sub {
        my (%opts) = @_;
        return {
            format_version => 1,
            system         => {
                os                  => 'freebsd',
                machine_id          => $opts{machine_id},
                system_uuid         => $opts{system_uuid},
                virtualization_type => $opts{virtualization_type} // 'vm',
                ssh_host_keys       => $opts{ssh_host_keys},
            },
            network_interfaces => [ map { { name => 'vtnet' . $_, mac => $opts{macs}[$_] } } 0 .. $#{ $opts{macs} // [] } ],
            ip_addresses => [ map { { interface => 'vtnet0', address => $_, family => 'inet' } } @{ $opts{ips} // [] } ],
        };
    };
    # a and b are cloned VMs, the jail runs on a and sees its interfaces
    my $key = 'SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8';
    $inventory->apply(
        $made{'clone-a'}->id,
        $report->(
            machine_id    => 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
            system_uuid   => '7A1C2B3A-4D5E-4F60-8A9B-0C1D2E3F4A5C',
            ssh_host_keys => $key . ',SHA256:AAAAbbbbCCCCddddEEEEffffGGGGhhhhIIIIjjjjKKK',
            macs          => ['52:54:00:12:34:56'],
            ips           => [ '192.0.2.50', '192.0.2.51', '192.0.2.60' ]
        ),
        'test'
    );
    $inventory->apply(
        $made{'clone-b'}->id,
        $report->(
            machine_id    => 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
            system_uuid   => '7a1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5c',
            ssh_host_keys => $key,
            macs          => [ '52:54:00:12:34:56', '00:00:5e:00:01:07' ],
            ips           => [ '192.0.2.50', '192.0.2.60' ]
        ),
        'test'
    );
    $inventory->apply(
        $made{'clone-jail'}->id,
        $report->(
            virtualization_type => 'container',
            system_uuid         => '7A1C2B3A-4D5E-4F60-8A9B-0C1D2E3F4A5C',
            macs                => ['52:54:00:12:34:56'],
            ips                 => ['192.0.2.51']
        ),
        'test'
    );
    $inventory->apply( $made{'clone-c'}->id, $report->( macs => ['00:00:5e:00:01:07'] ), 'test' );
    $made{'clone-jail'}->update( { host_instance_id => $made{'clone-a'}->id, host_kind => 'jail' } );

    my $clones = sub {
        return {
            map { $_->{kind} . ' ' . $_->{value} => $_->{instances} }
              @{ run_cmd( $root, 'inventory.clones', { instances => ['clone-*'], %{ $_[0] // {} } } )->{rows} }
        };
    };
    is_deeply(
        $clones->(),
        {
            'machine_id a1b2c3d4e5f60718293a4b5c6d7e8f90'   => [ 'www:web:clone-a', 'www:web:clone-b' ],
            'system_uuid 7a1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5c' => [ 'www:web:clone-a', 'www:web:clone-b' ],
            'ssh_host_key ' . $key                           => [ 'www:web:clone-a', 'www:web:clone-b' ],
            'mac 52:54:00:12:34:56'                          => [ 'www:web:clone-a', 'www:web:clone-b' ],
            'ip 192.0.2.50'                                  => [ 'www:web:clone-a', 'www:web:clone-b' ],
            'ip 192.0.2.60'                                  => [ 'www:web:clone-a', 'www:web:clone-b' ],
        },
        'clones found, the jail and its host and the VRRP MAC left out'
    );
    is_deeply( [ sort keys( %{ $clones->( { kinds => ['ssh_host_key'] } ) } ) ],
        [ 'ssh_host_key ' . $key ], 'clones by kind' );
    ok( !eval { run_cmd( $root, 'inventory.clones', { kinds => ['nope'] } ); 1 }, 'clones refuses an unknown kind' );
    is_deeply( $clones->( { instances => ['clone-a'] } ), {}, 'clones only compares the instances matched' );

    $dn->config->{clone_ignore} = [ 'ip:192.0.2.48/30', 'mac:52:54:00:*' ];
    is_deeply(
        [ sort grep { /\A(?:ip|mac) / } keys( %{ $clones->() } ) ],
        ['ip 192.0.2.60'],
        'clone_ignore leaves out addresses and MACs'
    );
    $dn->config->{clone_ignore} = [];
    ok( run_cmd( $root, 'extend', {} )->{instances}{clones} >= 2, 'extend counts cloned instances' );

    my @found = grep { $_->{type} eq 'system' } @{ run_cmd( $root, 'inventory.find', { value => lc($key) } )->{rows} };
    is_deeply(
        [ sort map { $_->{full_name} } @found ],
        [ 'www:web:clone-a', 'www:web:clone-b' ],
        'find takes a SSH host key fingerprint'
    );
    is( $found[0]{row}{ssh_host_keys} =~ /nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8/ ? 1 : 0,
        1, 'fingerprints keep their case' );

    $_->delete foreach ( values(%made) );
}

# failure correlation, see FAILURE CORRELATION in Monitoring::Sneck::DangerNoodle::Jobs
{
    my $web01     = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
    my %made;
    my %bios = ( 'corr-a' => '2.1', 'corr-b' => '2.4', 'corr-c' => '2.1' );
    foreach my $name ( sort( keys(%bios) ) ) {
        $made{$name} = $schema->resultset('Instance')->create(
            {
                name     => $name,
                slug_id  => $web01->slug_id,
                group_id => $web01->group_id,
                api_key  => substr( Digest::SHA::sha1_hex($name), 0, 40 ),
                lastseen => \'now()',
            }
        );
        $inventory->apply(
            $made{$name}->id,
            {
                format_version => 1,
                system         => { os => 'freebsd', os_release => '14.3', bios_version => $bios{$name} },
                packages       => [ { name => 'zsh', version => '5.9' } ],
            },
            'test'
        );
    } ## end foreach my $name ( sort( keys(%bios) ) )
    my $job = run_cmd( $root, 'job.create',
        { job_type => 'shell', job_details => { run => 'w' }, instance_targets => ['corr-*'] } )->{row};
    my %task_of = map { $_->instance_id => $_ } $schema->resultset('Task')->search( { job_id => $job->{id} } )->all;
    $task_of{ $made{'corr-a'}->id }->update( { state => 'failed' } );
    $task_of{ $made{'corr-b'}->id }->update( { state => 'ok' } );
    $task_of{ $made{'corr-c'}->id }->update( { released_at => undef } );
    # what the failed task changed afterwards does not count
    $inventory->apply(
        $made{'corr-a'}->id,
        { format_version => 1, system => { os => 'freebsd', os_release => '14.3', bios_version => '9.9' } }, 'test'
    );

    my $correlated = run_cmd( $root, 'job.correlate', { id => $job->{id} } );
    is_deeply(
        [ @{$correlated}{qw(failed succeeded remaining)} ],
        [ 1, 1, 1 ], 'job.correlate counts each outcome'
    );
    ok( defined( $correlated->{as_of} ), 'job.correlate goes by the inventory as of the job' );
    is_deeply(
        $correlated->{rows}[0],
        {
            feature   => 'system.bios_version=2.1',
            present   => 1,
            score     => 1,
            failed    => 1,
            succeeded => 0,
            remaining => 1
        },
        'job.correlate finds the BIOS version, and the remaining target sharing it'
    );
    ok( !( grep { $_->{feature} =~ /zsh|os_release/ } @{ $correlated->{rows} } ), 'what all share is left out' );
    ok( !eval { run_cmd( $ops, 'job.correlate', { id => $job->{id} } ); 1 }, 'job.correlate needs its permissions' );
    ok( !eval { run_cmd( $root, 'job.correlate', { id => $job->{id}, limit => 0 } ); 1 }, 'job.correlate bad limit' );

    $schema->resultset('Job')->find( $job->{id} )->delete;
    $_->delete foreach ( values(%made) );
}

# soak gates, see SOAK in Monitoring::Sneck::DangerNoodle::Jobs
{
    my $web01     = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
    my %made;
    foreach my $name (qw(soak-a soak-b)) {
        $made{$name} = $schema->resultset('Instance')->create(
            {
                name     => $name,
                slug_id  => $web01->slug_id,
                group_id => $web01->group_id,
                api_key  => substr( Digest::SHA::sha1_hex($name), 0, 40 ),
                lastseen => \'now()',
            }
        );
    }
    my $canary = $made{'soak-a'};
    my $report = sub {
        my ( $instance, $version ) = @_;
        $inventory->apply(
            $instance->id,
            {
                format_version => 1,
                system         => { os => 'freebsd', os_release => '14.3' },
                packages       => [ { name => 'zsh', version => $version, arch => 'amd64' } ],
            },
            'test'
        );
    };
    $report->( $_, '5.8' ) foreach ( values(%made) );
    $schema->resultset('SneckStatus')->create( { instance_id => $canary->id, ok => 1, received_at => \'now()' } );
    my $http = $schema->resultset('SneckCheck')->create( { instance_id => $canary->id, name => 'http', state => 'ok' } );

    my %soak_job = (
        job_type         => 'shell',
        job_details      => { run => 'pkg upgrade -y zsh' },
        instance_targets => ['soak-*'],
        canary           => ['www:web:soak-a'],
        soak             => 3600,
    );
    ok( !eval { run_cmd( $root, 'job.create', { %soak_job, canary => [] } ); 1 }, 'soak needs canaries' );
    ok( !eval { run_cmd( $root, 'job.create', { %soak_job, soak_fail => 'shrug' } ); 1 }, 'bad soak_fail' );
    ok( !eval { run_cmd( $root, 'job.create', { %soak_job, soak => undef, soak_fail => 'hold' } ); 1 },
        'soak_fail needs soak' );
    ok( !eval { run_cmd( $root, 'job.create', { %soak_job, soak => 'long' } ); 1 }, 'bad soak' );

    # Runs the canary's task, its agent then reporting the version given.
    my $run_canary = sub {
        my ( $job_id, $version ) = @_;
        my $task = $schema->resultset('Task')->search( { job_id => $job_id, instance_id => $canary->id } )->first;
        $task->update( { state => 'ok', pickup_time => \'now()' } );
        $report->( $canary, $version );
        return $task;
    };
    my $soak_of = sub {
        my ($task) = @_;
        $task->discard_changes;
        return $task->soak // 'none';
    };

    # passing
    my $passing = run_cmd( $root, 'job.create', \%soak_job )->{row};
    is( $passing->{soak}, 3600, 'job stores its soak' );
    my $passing_task = $run_canary->( $passing->{id}, '5.9' );
    $jobs->advance_stages;
    is( $soak_of->($passing_task), 'soaking', 'the canary soaks once its inventory comes' );
    is_deeply( [ values( %{ $passing_task->soak_rows->{packages} } ) ],
        [ { version => '5.9' } ], 'what the task changed is what must hold' );
    is( $schema->resultset('Job')->find( $passing->{id} )->stage, 0, 'the next stage waits' );
    ok( run_cmd( $root, 'extend', {} )->{jobs}{soaking} >= 1, 'extend counts soaking jobs' );
    $passing_task->update( { soak_since => \q{now() - interval '2 hours'} } );
    $schema->resultset('InvAreaSystem')->search( { instance_id => $canary->id } )
      ->update( { collected_at => \q{now() - interval '90 minutes'} } );
    $jobs->advance_stages;
    is( $soak_of->($passing_task), 'soaking', 'not passed without an inventory since the soak ended' );
    $report->( $canary, '5.9' );
    $jobs->advance_stages;
    is( $soak_of->($passing_task), 'passed', 'passed once it held and an inventory came' );
    is( $schema->resultset('Job')->find( $passing->{id} )->stage, 1, 'and the next stage released' );

    # a rolled back change halts it
    my $halting      = run_cmd( $root, 'job.create', \%soak_job )->{row};
    my $halting_task = $run_canary->( $halting->{id}, '6.0' );
    $jobs->advance_stages;
    is( $soak_of->($halting_task), 'soaking', 'soaking again' );
    $report->( $canary, '5.9' );
    $jobs->advance_stages;
    is( $soak_of->($halting_task), 'failed', 'a rolled back change fails it' );
    like( $halting_task->soak_detail, qr/version is no longer 6\.0/, 'saying what' );
    ok( $schema->resultset('Job')->find( $halting->{id} )->halted, 'and halts the job' );

    # held, a sneck check going critical starting the clock again
    my $holding      = run_cmd( $root, 'job.create', { %soak_job, soak_fail => 'hold', sneckary => ['http'] } )->{row};
    my $holding_task = $run_canary->( $holding->{id}, '6.1' );
    $holding_task->update( { sneckary => 'passed' } );
    $jobs->advance_stages;
    $holding_task->update( { soak_since => \q{now() - interval '2 hours'} } );
    $http->update( { state => 'critical' } );
    $jobs->advance_stages;
    is( $soak_of->($holding_task), 'soaking', 'hold keeps it soaking' );
    like( $holding_task->soak_detail, qr/sneck check http went critical/, 'saying why' );
    ok( !$schema->resultset('Job')->find( $holding->{id} )->halted, 'without halting' );
    is(
        $schema->storage->dbh->selectrow_array(
            'SELECT soak_since > now() - interval \'1 minute\' FROM tasks WHERE id = ?',
            undef, $holding_task->id
        ),
        1,
        'and its clock starts again'
    );
    $jobs->release( $holding->{id} );
    is( $soak_of->($holding_task), 'skipped', 'job release skips the soak' );

    # templates and crons carry it to their jobs
    run_cmd(
        $root,
        'template.create',
        {
            name         => 'soak-tpl',
            job_type     => 'shell',
            job_details  => { run => 'w' },
            canary_count => 1,
            soak         => 7200,
            soak_fail    => 'hold'
        }
    );
    my $from_template = run_cmd( $root, 'job.create', { template => 'soak-tpl', instance_targets => ['soak-*'] } )->{row};
    is_deeply( [ @{$from_template}{qw(soak soak_fail)} ], [ 7200, 'hold' ], 'a job from a template takes its soak' );
    my $soak_cron = run_cmd( $root, 'cron.create',
        { name => 'soak-cron', schedule => '0 3 * * *', template => 'soak-tpl', instance_targets => ['soak-*'], soak => 600 } )->{row};
    is( $soak_cron->{soak}, 600, 'a cron overrides the soak' );
    run_cmd( $root, 'cron.delete',     { name => 'soak-cron' } );
    run_cmd( $root, 'template.delete', { name => 'soak-tpl' } );

    $http->update( { state => 'ok' } );
    $schema->resultset('Job')->find( $_->{id} )->delete foreach ( $passing, $halting, $holding, $from_template );
    $_->delete foreach ( values(%made) );
}

ok( !eval { Monitoring::Sneck::DangerNoodle::Inventory::validate_clone_ignore( ['ip:not-an-address'] ); 1 },
    'clone_ignore refuses a bad address' );
ok( !eval { Monitoring::Sneck::DangerNoodle::Inventory::validate_clone_ignore( ['serial:x'] ); 1 },
    'clone_ignore refuses an unknown kind' );

# blast radius, see BLAST RADIUS in Monitoring::Sneck::DangerNoodle::Inventory
{
    my $web01     = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
    my %new_instance = ( slug_id => $web01->slug_id, group_id => $web01->group_id );
    my $nas    = $schema->resultset('Instance')->create( { %new_instance, name => 'nas',    api_key => 'd' x 40 } );
    my $client = $schema->resultset('Instance')->create( { %new_instance, name => 'client', api_key => 'e' x 40 } );
    $inventory->apply(
        $nas->id,
        {
            format_version => 1,
            system         => { os => 'freebsd', hostname => 'nas.example.org' },
            shares         => [ { protocol => 'nfs', name => '/export', path => '/export', source => '/etc/exports' } ],
            share_clients  => [
                { protocol => 'nfs', name => '/export', client => '192.0.2.0/24', kind => 'network', options => 'rw' },
                { protocol => 'nfs', name => '/export', client => 'web-02',       kind => 'host',    options => 'ro' },
                { protocol => 'nfs', name => '/export', client => '*',            kind => 'any',     options => 'ro' },
            ],
            listening => [ { protocol => 'tcp', address => '*', port => 2049, commands => 'nfsd' } ],
        },
        'test'
    );
    $inventory->apply(
        $client->id,
        {
            format_version => 1,
            system         => { os => 'linux', hostname => 'client' },
            ip_addresses   => [ { interface => 'eth0', address => '192.0.2.77', prefix_length => 24, family => 'inet' } ],
            filesystems    => [ { mountpoint => '/srv', source => 'NAS:/export', fstype => 'nfs', size => 1 } ],
            fstab          => [ { kind => 'mount', mountpoint => '/mnt/old', device => 'nas.example.org:/export2', fstype => 'nfs' } ],
        },
        'test'
    );
    my $found = run_cmd( $root, 'instance.dependents', { name => 'www:web:nas' } );
    is( $found->{full_name}, 'www:web:nas', 'dependents names the instance' );
    is_deeply(
        [ map { $_->{full_name} . ' ' . $_->{via} } @{ $found->{dependents} } ],
        [
            'www:web:client client of nfs /export via 192.0.2.0/24',
            'www:web:client fstab nfs nas.example.org:/export2 at /mnt/old',
            'www:web:client mounts nfs NAS:/export at /srv',
            'www:web:web-01 client of nfs /export via 192.0.2.0/24',
            'www:web:web-02 client of nfs /export',
        ],
        'dependents by mount, fstab, network, and host'
    );
    is_deeply( $found->{others}, ['nfs /export is exported to anyone'], 'exports to anyone listed' );
    is( $found->{offers}[0]{port}, 2049, 'what it listens on' );
    is_deeply( run_cmd( $root, 'instance.dependents', { name => 'www:web:client' } )->{dependents},
        [], 'nothing depends on the client' );
    my $dry = run_cmd( $root, 'job.create',
        { job_type => 'reboot', job_details => { delay => 5 }, instance_targets => ['nas'], dry_run => 1 } );
    is( scalar( @{ $dry->{dependents} } ),                1,             'reboot dry run lists dependents' );
    is( $dry->{dependents}[0]{full_name},                 'www:web:nas', 'for the target' );
    is( scalar( @{ $dry->{dependents}[0]{dependents} } ), 5,             'all of them' );
    my $shell_dry = run_cmd( $root, 'job.create',
        { job_type => 'shell', job_details => { run => 'uptime' }, instance_targets => ['nas'], dry_run => 1 } );
    is_deeply( $shell_dry->{dependents}, [], 'a shell job does not' );

    # spread_by keeps the pair apart, the nas and client given the same var
    my $spread_dry = run_cmd(
        $root,
        'job.create',
        {
            job_type         => 'shell',
            job_details      => { run => 'uptime' },
            instance_targets => [ 'nas', 'client', 'web-01' ],
            spread_by        => 'chassis',
            dry_run          => 1
        }
    );
    is( scalar( @{ $spread_dry->{stages} } ), 1, 'nothing to spread by, one stage' );
    $schema->resultset('InvAreaSystem')->search( { instance_id => [ $nas->id, $client->id ] } )
      ->update( { chassis_serial => 'CHASSIS-1' } );
    $spread_dry = run_cmd(
        $root,
        'job.create',
        {
            job_type         => 'shell',
            job_details      => { run => 'uptime' },
            instance_targets => [ 'nas', 'client', 'web-01' ],
            spread_by        => 'chassis',
            dry_run          => 1
        }
    );
    is_deeply( $spread_dry->{stages}, [ [ 'www:web:nas', 'www:web:web-01' ], ['www:web:client'] ],
        'spread by chassis, one per chassis per stage, the older first' );
    like( $spread_dry->{values}{spread_by}, qr/\Achassis\z/, 'spread_by in the values' );
    ok( !eval { run_cmd( $root, 'job.create',
                { job_type => 'shell', job_details => { run => 'uptime' }, instance_targets => ['nas'], spread_by => 'pool', dry_run => 1 } ); 1 },
        'bad spread_by refused' );

    # iSCSI, the client logged into a target the nas serves
    $inventory->apply(
        $nas->id,
        {
            format_version => 1,
            system         => { os => 'freebsd', hostname => 'nas.example.org' },
            iscsi_targets  => [
                {
                    target     => 'iqn.2012-06.org.example:tank',
                    kind       => 'ctld',
                    auth       => 'chap',
                    initiators => 'iqn.1993-08.org.debian:01:client',
                    enabled    => 1,
                    persisted  => 1
                },
                { target => 'iqn.2012-06.org.example:open', kind => 'ctld', auth => 'none', initiators => '*', enabled => 1 },
            ],
            iscsi_luns => [ { target => 'iqn.2012-06.org.example:tank', lun => 0, path => '/dev/zvol/tank/vol0', serial => 'NASLUN0001' } ],
            iscsi_target_sessions => [
                { target => 'iqn.2012-06.org.example:tank', initiator => 'iqn.1993-08.org.debian:01:client', address => '192.0.2.77' },
                { target => 'iqn.2012-06.org.example:tank', initiator => 'iqn.1998-01.com.vmware:esx1',      address => '192.0.2.40' },
            ],
        },
        'test'
    );
    $inventory->apply(
        $client->id,
        {
            format_version => 1,
            system         => { os => 'linux', hostname => 'client' },
            iscsi_sessions => [
                {
                    target    => 'IQN.2012-06.org.example:tank',
                    portal    => '192.0.2.10:3260',
                    initiator => 'iqn.1993-08.org.debian:01:client',
                    state     => 'logged_in',
                    devices   => 'sdb'
                }
            ],
        },
        'test'
    );
    my $iscsi = run_cmd( $root, 'instance.dependents', { name => 'www:web:nas' } );
    is_deeply(
        [ map { $_->{full_name} . ' ' . $_->{via} } @{ $iscsi->{dependents} } ],
        ['www:web:client iscsi initiator of iqn.2012-06.org.example:tank'],
        'iSCSI initiator of a target it serves, IQN case ignored'
    );
    is_deeply(
        $iscsi->{others},
        [
            'iscsi iqn.2012-06.org.example:open is open to any initiator',
            'iscsi iqn.2012-06.org.example:tank is used by iqn.1998-01.com.vmware:esx1 from 192.0.2.40',
        ],
        'open targets and initiators that are no instance'
    );
    is( scalar( @{ run_cmd( $root, 'inventory.find', { value => 'naslun0001' } )->{rows} } ), 1, 'find a LUN by serial' );
    my $raid_report = {
        format_version => 1,
        system         => { os => 'linux', hostname => 'client' },
        raid_controllers => [ { controller => '0000:03:00.0', model => 'PERC H710 Mini', serial => '3AL03PM' } ],
        raid_volumes     => [
            { controller => '0000:03:00.0', volume => 0, size => 299439751168, cache_policy => 'write_through' }
        ],
        raid_disks => [
            {
                controller => '0000:03:00.0',
                slot       => '2I:1:6',
                serial     => 'Z1X20006',
                state      => 'failed',
                wwn        => '5000C50070AE94FC',
                size       => 299999170658,
                media      => 'hdd',
            }
        ],
    };
    $inventory->apply( $client->id, $raid_report, 'test' );
    my $raid_found = run_cmd( $root, 'inventory.find', { value => 'z1x20006' } )->{rows};
    is_deeply( [ map { $_->{type} } @{$raid_found} ], ['raid_disks'], 'find a disk behind a RAID controller by serial' );
    $raid_found = run_cmd( $root, 'inventory.find', { value => '5000c50070ae94fc' } )->{rows};
    is_deeply( [ map { $_->{type} } @{$raid_found} ], ['raid_disks'], 'find a disk behind a RAID controller by WWN' );
    $raid_found = run_cmd( $root, 'inventory.find', { value => '3al03pm' } )->{rows};
    is_deeply( [ map { $_->{type} } @{$raid_found} ], ['raid_controllers'], 'find a RAID controller by serial' );

    # a controller not read this time has its rows left alone, the rest
    # updated, and one neither sent nor listed removed
    my $all_three = sub {
        my ($values) = @_;
        return { map { $_ => $values } qw(raid_controllers raid_volumes raid_disks) };
    };
    my $raid_changes = $inventory->apply(
        $client->id,
        {
            format_version   => 1,
            system           => $raid_report->{system},
            raid_controllers => [ { controller => '0000:05:00.0', model => 'PERC H730P', serial => '5BL04QN' } ],
            raid_volumes     => [],
            raid_disks       => [],
            partial          => $all_three->( ['0000:03:00.0'] ),
        },
        'test'
    );
    is_deeply(
        [ map { $raid_changes->{$_}{removed} } qw(raid_controllers raid_volumes raid_disks) ],
        [ 0, 0, 0 ],
        'an unread controller, its rows left alone'
    );
    is( $raid_changes->{raid_controllers}{added}, 1, 'and the one read still added' );
    $raid_changes = $inventory->apply(
        $client->id,
        {
            format_version   => 1,
            system           => $raid_report->{system},
            raid_controllers => [],
            raid_volumes     => [],
            raid_disks       => [],
            partial          => $all_three->( ['0000:05:00.0'] ),
        },
        'test'
    );
    is_deeply(
        [ map { $raid_changes->{$_}{removed} } qw(raid_controllers raid_volumes raid_disks) ],
        [ 1, 1, 1 ],
        'a controller neither sent nor unread, its rows removed'
    );

    # pools and volumes, a kind whose tool failed left alone, by kind
    my %lvm_and_zfs = (
        format_version  => 1,
        system          => $raid_report->{system},
        storage_pools   => [ { name => 'vg0', kind => 'lvm' }, { name => 'tank', kind => 'zfs' } ],
        storage_volumes => [
            { kind => 'lvm', pool => 'lvm/vg0',  name => 'root' },
            { kind => 'zfs', pool => 'zfs/tank', name => 'vol0' },
        ],
    );
    $inventory->apply( $client->id, \%lvm_and_zfs, 'test' );
    my $pool_changes = $inventory->apply(
        $client->id,
        {
            %lvm_and_zfs,
            storage_pools   => [ { name => 'tank', kind => 'zfs' } ],
            storage_volumes => [ { kind => 'zfs', pool => 'zfs/tank', name => 'vol0' } ],
            partial         => { storage_pools => ['lvm'], storage_volumes => ['lvm'] },
        },
        'test'
    );
    is_deeply(
        [ map { $pool_changes->{$_}{removed} } qw(storage_pools storage_volumes) ],
        [ 0, 0 ],
        'LVM not read, its pools and volumes left alone'
    );
    is(
        $schema->resultset('InvAreaStorageVolumes')
          ->search( { instance_id => $client->id, kind => 'lvm', present => 1 } )->count,
        1,
        'the LVM volume, with its kind'
    );
    $pool_changes = $inventory->apply( $client->id, { %lvm_and_zfs, storage_pools => [], storage_volumes => [] }, 'test' );
    is_deeply(
        [ map { $pool_changes->{$_}{removed} } qw(storage_pools storage_volumes) ],
        [ 2, 2 ],
        'all read and gone, removed'
    );
    $inventory->apply( $client->id, $raid_report, 'test' );

    # neighbors, a switch and a instance cabled to another
    {
        $inventory->apply(
            $nas->id,
            {
                format_version     => 1,
                system             => { os => 'freebsd', hostname => 'nas.example.org' },
                network_interfaces => [ { name => 'igb1', mac => '52:54:00:AA:BB:01' } ],
                network_neighbors  => [
                    {
                        interface       => 'igb0',
                        protocol        => 'lldp',
                        chassis_id      => '00:1c:73:aa:bb:01',
                        chassis_id_type => 'mac',
                        system_name     => 'core-sw1.example.com',
                        port_id         => 'Ethernet12',
                        vlan_id         => 100,
                    }
                ],
            },
            'test'
        );
        $inventory->apply(
            $client->id,
            {
                format_version    => 1,
                system            => { os => 'linux', hostname => 'client' },
                network_neighbors => [
                    {
                        interface       => 'eth0',
                        protocol        => 'lldp',
                        chassis_id      => '52:54:00:aa:bb:01',
                        chassis_id_type => 'mac',
                        system_name     => 'storage-box',
                        port_id         => 'igb1',
                    }
                ],
            },
            'test'
        );
        my $links = sub {
            my ($name) = @_;
            return [ map { $_->{full_name} . ' ' . $_->{via} } grep { $_->{via} =~ /\Alinked/ }
                  @{ run_cmd( $root, 'instance.dependents', { name => $name } )->{dependents} } ];
        };
        is_deeply( $links->('www:web:nas'), ['www:web:client linked on eth0 to igb1'], 'linked by the MAC it heard' );
        is_deeply( $links->('www:web:client'), ['www:web:nas linked on igb1 to eth0'], 'and the other way' );
        is_deeply(
            [ map { join( ' ', map { $_ // '-' } @{$_}{qw(interface system_name port_id vlan_id linked)} ) }
                  @{ run_cmd( $root, 'instance.show', { name => 'www:web:nas' } )->{neighbors} } ],
            ['igb0 core-sw1.example.com Ethernet12 100 -'],
            'a switch, no instance'
        );
        is( run_cmd( $root, 'instance.show', { name => 'www:web:client' } )->{neighbors}[0]{linked},
            'www:web:nas', 'a neighbor that is a instance' );
        is_deeply(
            [ map { $_->{linked} } @{ run_cmd( $root, 'inventory.show', { name => 'www:web:client', type => 'network_neighbors' } )->{network_neighbors} } ],
            ['www:web:nas'],
            'inventory show links neighbors too'
        );
        is( run_cmd( $root, 'inventory.show', { name => 'www:web:nas', type => 'network_neighbors' } )->{network_neighbors}[0]{linked},
            undef, 'a switch links to nothing' );
        my $switch = run_cmd( $root, 'inventory.find', { value => 'core-sw1' } )->{rows};
        is_deeply( [ map { $_->{type} . ' ' . join( ',', @{ $_->{matched} } ) } @{$switch} ],
            ['network_neighbors system_name'], 'a switch found by its short name' );
        is( scalar( @{ run_cmd( $root, 'inventory.find', { value => '00:1C:73:AA:BB:01' } )->{rows} } ),
            1, 'and by its chassis MAC' );
        is( scalar( @{ run_cmd( $root, 'inventory.find', { value => 'core' } )->{rows} } ), 0, 'not by part of a name' );

        # spread by the switch behind the uplink
        my $uplinks = sub {
            my ( $id, $neighbors, $interfaces ) = @_;
            $inventory->apply(
                $id,
                {
                    format_version     => 1,
                    system             => { os => 'linux', hostname => 'host-' . $id },
                    network_interfaces => $interfaces,
                    routes => [ { destination => 'default', gateway => '192.0.2.1', interface => 'bond0', family => 'inet', kind => 'default' } ],
                    network_neighbors => $neighbors,
                },
                'test'
            );
        };
        my @bond = (
            { name => 'bond0', kind => 'bond', members => 'eth0,eth1' },
            { name => 'eth0',  kind => 'physical' },
            { name => 'eth1',  kind => 'physical' },
            { name => 'eth9',  kind => 'physical' },
        );
        $uplinks->(
            $nas->id,
            [
                { interface => 'eth0', chassis_id => 'a1', system_name => 'core-sw1.example.com', port_id => '1', capabilities => 'bridge,router' },
                { interface => 'eth9', chassis_id => 'a9', system_name => 'oob-sw', port_id => '9', capabilities => 'bridge' },
            ],
            \@bond
        );
        $uplinks->(
            $client->id,
            [
                { interface => 'eth1', chassis_id => 'b1', system_name => 'core-sw1', port_id => '2' },
                { interface => 'eth0', chassis_id => 'b2', system_name => 'SEP0012ABCD3456', port_id => 'Port 1', capabilities => 'bridge,tel' },
            ],
            \@bond
        );
        my $spread_switch = sub {
            return run_cmd(
                $root,
                'job.create',
                {
                    job_type         => 'shell',
                    job_details      => { run => 'uptime' },
                    instance_targets => [ 'nas', 'client' ],
                    spread_by        => 'switch',
                    dry_run          => 1
                }
            );
        };
        my $by_switch = $spread_switch->();
        is( scalar( @{ $by_switch->{stages} } ), 2, 'both behind core-sw1, apart' );
        is_deeply( $by_switch->{spread}, { 'www:web:nas' => 'core-sw1', 'www:web:client' => 'core-sw1' },
            'by the uplink, not the out of band switch, a phone left out' );
        $uplinks->( $client->id, [], \@bond );
        $by_switch = $spread_switch->();
        is( scalar( @{ $by_switch->{stages} } ), 1, 'nothing heard on the client, together' );
        my $cmdb = $schema->resultset('CmdbSystem')
          ->create( { full_name => 'www:web:client', instance_id => $client->id, vars => { cabling => { eth1 => { switch => 'Core-SW1' } } } } );
        $by_switch = $spread_switch->();
        is( $by_switch->{spread}{'www:web:client'}, 'core-sw1', 'the cabling var used when nothing is heard' );
        is( scalar( @{ $by_switch->{stages} } ), 2, 'and apart again' );
        $cmdb->delete;
    }
    # nameservers, time servers, and gateways
    {
        my $ns    = $schema->resultset('Instance')->create( { %new_instance, name => 'ns',    api_key => 'f' x 40 } );
        my $user  = $schema->resultset('Instance')->create( { %new_instance, name => 'user',  api_key => 'g' x 40 } );
        my $user2 = $schema->resultset('Instance')->create( { %new_instance, name => 'user2', api_key => 'h' x 40 } );
        $inventory->apply(
            $ns->id,
            {
                format_version => 1,
                system         => { os => 'freebsd', hostname => 'ns.example.org' },
                ip_addresses   => [
                    { interface => 'vtnet0', address => '198.51.100.53', prefix_length => 24, family => 'inet' },
                    { interface => 'lo0',    address => '127.0.0.1',     prefix_length => 8,  family => 'inet' },
                    { interface => 'vtnet0', address => 'fe80::1',       prefix_length => 64, family => 'inet6' },
                ],
            },
            'test'
        );
        $inventory->apply(
            $user->id,
            {
                format_version => 1,
                system         => { os => 'linux', hostname => 'user' },
                dns_servers    => [
                    { address => '198.51.100.53', position => 1 },
                    { address => '198.51.100.54', position => 2 },
                ],
                time_servers => [ { name => 'NS.example.org.', kind => 'server', configured => 1 } ],
                routes       => [
                    { destination => 'default', gateway => '198.51.100.53', interface => 'eth0', family => 'inet', kind => 'default' },
                    { destination => '198.51.100.0/24', interface => 'eth0', family => 'inet', kind => 'connected' },
                ],
            },
            'test'
        );
        $inventory->apply(
            $user2->id,
            {
                format_version => 1,
                system         => { os => 'linux', hostname => 'user2' },
                dns_servers    => [ { address => '198.51.100.53', position => 1 } ],
                time_servers   => [ { name => '127.0.0.1', kind => 'server', configured => 1 } ],
                routes =>
                    [ { destination => 'default', gateway => 'fe80::1%eth0', interface => 'eth0', family => 'inet6', kind => 'default' } ],
            },
            'test'
        );
        is_deeply(
            [ map { $_->{full_name} . ' ' . $_->{via} } @{ run_cmd( $root, 'instance.dependents', { name => 'www:web:ns' } )->{dependents} } ],
            [
                'www:web:user nameserver 198.51.100.53, 1 of 2',
                'www:web:user ntp server NS.example.org.',
                'www:web:user routes default via 198.51.100.53 on eth0',
                'www:web:user2 nameserver 198.51.100.53, its only one',
            ],
            'dependents by nameserver, time server, and gateway, not by loopback or link local'
        );
        ok( ( grep { !$Monitoring::Sneck::DangerNoodle::Jobs::DISRUPTS_DEPENDENTS{$_} } qw(time_config logging_config service_config package) ) == 0,
            'time_config, logging_config, service_config, and package warn of dependents' );
        run_cmd( $root, 'instance.delete', { name => 'www:web:' . $_ } ) foreach qw(ns user user2);
    }
    my $raid_volume = $schema->resultset('InvAreaRaidVolumes')->search( { instance_id => $client->id } )->first;
    is_deeply( [ $raid_volume->size, $raid_volume->cache_policy ], [ 299439751168, 'write_through' ],
        'RAID volume size and cache policy' );

    run_cmd( $root, 'instance.delete', { name => 'www:web:nas' } );
    run_cmd( $root, 'instance.delete', { name => 'www:web:client' } );
}
is(
    scalar(
        @{
            run_cmd(
                $root, 'inventory.find',
                { value => 'sha256:' . ( 'b' x 64 ) }
            )->{rows}
        }
    ),
    1,
    'find a OSLVM by image digest'
);
is( $show->{virtual_machines}[0]{running}, 0, 'stopped VM kept' );
my $virtualized = sub {
    return [
        map { $_->{full_name} } @{
            run_cmd( $root, 'instance.list', { virtualizations => [@_] } )
              ->{rows}
        }
    ];
};
is_deeply( $virtualized->('vm'), ['www:web:web-01'],
    'instance.list by virtualization type' );
is_deeply( $virtualized->('kvm'), ['www:web:web-01'],
    'instance.list by virtualization name' );
is_deeply( $virtualized->('container'),
    [], 'instance.list by other virtualization' );
ok(
    !eval { run_cmd( $root, 'instance.list', { virtualizations => 'vm' } ); 1 },
    'virtualizations must be a array'
);
my $ip_found = run_cmd( $root, 'inventory.find', { value => '2001:db8::10' } );
is_deeply( [ map { $_->{type} } @{ $ip_found->{rows} } ],
    ['ip_addresses'], 'find ip' );
is(
    scalar(
        @{
            run_cmd( $root, 'inventory.find',
                { value => '0F3C9A1E5B7D4C2A8E6F1B3D5A7C9E0F' } )->{rows}
        }
    ),
    1,
    'find machine id'
);
is(
    scalar(
        @{
            run_cmd( $root, 'inventory.find',
                { value => 'a1b2c3d4:e5f60718:293a4b5c:6d7e8f90' } )->{rows}
        }
    ),
    1,
    'find pool uuid'
);
is(
    scalar(
        @{
            run_cmd( $root, 'inventory.list',
                { type => 'filesystems', groups => ['web'] } )->{rows}
        }
    ),
    1,
    'list filesystems'
);
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%report )
  ->status_is(200)
  ->json_is(
    '/changes/ip_addresses/removed' => 2,
    'addresses gone when no longer reported'
  );

ok( !eval { run_cmd( $ops, 'inventory.list', { type => 'cpus' } ); 1 },
    'inventory.list denied' );
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'inventory.list',
        nss_groups => ['ops'],
        instances  => ['web-02']
    }
);
is(
    scalar(
        @{ run_cmd( $ops, 'inventory.list', { type => 'cpus' } )->{rows} }
    ),
    0,
    'list filtered by ACL'
);
is(
    scalar(
        @{
            run_cmd( $ops, 'inventory.find', { value => 'USBSERIAL' } )->{rows}
        }
    ),
    0,
    'find filtered by ACL'
);
ok(
    !eval {
        run_cmd( $ops, 'inventory.show', { name => 'www:web:web-01' } );
        1;
    },
    'show denied out of scope'
);
is(
    scalar(
        @{
            run_cmd(
                $root, 'inventory.list',
                { type => 'cpus', groups => ['web'] }
            )->{rows}
        }
    ),
    1, 'list'
);
ok( !eval { run_cmd( $root, 'inventory.list', { type => 'nope' } ); 1 },
    'bad type' );

# inventory job
$job = run_cmd( $root, 'job.create',
    { job_type => 'inventory', instance_targets => ['web-01'] } );
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/pickup" => \%auth_new )
  ->status_is(200);
my %job_report =
  ( %report, system => { %{ $report{system} }, kernel => '6.12.0' } );
$t->post_ok(
    "/api/v1/task/$job->{tasks}[0]{id}/finish" => \%auth_new => form => {
        state  => 'ok',
        exit   => 0,
        stdout => {
            content  => JSON->new->encode( \%job_report ),
            filename => 'stdout'
        },
    }
)->status_is(200);
is( $schema->resultset('Task')->find( $job->{tasks}[0]{id} )->state,
    'ok', 'inventory task ok' );
is(
    run_cmd(
        $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' }
    )->{system}{kernel},
    '6.12.0',
    'inventory job stored'
);

$job = run_cmd( $root, 'job.create',
    { job_type => 'inventory', instance_targets => ['web-01'] } );
$t->post_ok( "/api/v1/task/$job->{tasks}[0]{id}/pickup" => \%auth_new )
  ->status_is(200);
$t->post_ok(
    "/api/v1/task/$job->{tasks}[0]{id}/finish" => \%auth_new => form => {
        state  => 'ok',
        exit   => 0,
        stdout => { content => 'not json', filename => 'stdout' }
    }
)->status_is(200);
is( $schema->resultset('Task')->find( $job->{tasks}[0]{id} )->state,
    'errored', 'bad inventory is errored' );
like(
    MIME::Base64::decode_base64(
        run_cmd(
            $root, 'task.output',
            { id => $job->{tasks}[0]{id}, stream => 'stderr' }
        )->{data}
    ),
    qr/failed to store inventory/,
    'reason in stderr'
);

# crons
my %cron_base = (
    job_type         => 'shell',
    job_details      => { run => 'uptime' },
    instance_targets => ['web-0*'],
);
ok(
    !eval {
        run_cmd( $root, 'cron.create',
            { %cron_base, name => 'bad', schedule => '61 * * * *' } );
        1;
    },
    'bad schedule refused'
);
like( $EVAL_ERROR, qr/out of range/, 'bad schedule error' );
ok(
    !eval {
        run_cmd(
            $root,
            'cron.create',
            {
                %cron_base,
                name             => 'bad',
                schedule         => '@daily',
                instance_targets => []
            }
        );
        1;
    },
    'cron without targets refused'
);
ok(
    !eval {
        run_cmd(
            $root,
            'cron.create',
            {
                %cron_base,
                name        => 'bad',
                schedule    => '@daily',
                job_details => {}
            }
        );
        1;
    },
    'cron with bad details refused'
);
like( $EVAL_ERROR, qr/"run" is required/, 'bad details error' );
ok(
    !eval {
        run_cmd(
            $root,
            'cron.create',
            {
                %cron_base,
                name     => 'bad',
                schedule => '@daily',
                timezone => 'Nope/Nope'
            }
        );
        1;
    },
    'bad timezone refused'
);

my $cron = run_cmd(
    $root,
    'cron.create',
    {
        %cron_base,
        name     => 'uptime',
        schedule => '*/5 * * * *',
        timezone => 'America/Chicago'
    }
)->{row};
ok( defined( $cron->{next_run} ), 'next_run set' );
is( $cron->{created_by}, 'nss:root', 'cron created_by' );
like( $cron->{next_run_local},
    qr/ C[DS]T\z/, 'next_run_local in the cron timezone' );
ok(
    !eval {
        run_cmd( $root, 'cron.create',
            { %cron_base, name => 'uptime', schedule => '@daily' } );
        1;
    },
    'duplicate name refused'
);

my $cron_shown = run_cmd( $root, 'cron.show', { name => 'uptime' } );
is( scalar( @{ $cron_shown->{targets} } ),  2, 'cron show targets' );
is( scalar( @{ $cron_shown->{upcoming} } ), 5, 'cron show upcoming' );
is( scalar( @{ run_cmd( $root, 'cron.list', {} )->{rows} } ), 1, 'cron list' );

my $cron_row = $schema->resultset('Cron')->find( { name => 'uptime' } );
my $make_due = sub {
    my ($ago) = @_;
    $cron_row->update(
        { next_run => \[ q{now() - make_interval( secs => ? )}, $ago // 10 ] }
    );
};
my $not_due = sub {
    return $schema->resultset('Cron')
      ->search( { id => $cron_row->id, next_run => { '>' => \'now()' } } )
      ->count;
};

$make_due->();
my $fired = $daemon->{cron}->fire_due;
is( scalar( @{$fired} ), 1, 'cron fired' );
like( $fired->[0]{status}, qr/\Acreated job \d+\z/, 'fired status' );
my $cron_job = $schema->resultset('Job')->find( $fired->[0]{job_id} );
is( $cron_job->cron_id,      $cron_row->id, 'job cron_id' );
is( $cron_job->created_by,   'cron:uptime', 'job created_by' );
is( $cron_job->name,         'uptime',      'job name' );
is( $cron_job->tasks->count, 2,             'job tasks' );
is(
    $schema->resultset('JobHistory')
      ->search( { job_id => $cron_job->id } )
      ->first->changed_by,
    'cron:uptime',
    'job history changed_by'
);
is( scalar( @{ $daemon->{cron}->fire_due } ), 0, 'not due again' );
ok( $not_due->(), 'next_run moved to the future' );
$cron_row->discard_changes;
is( $cron_row->last_job_id, $cron_job->id,       'last_job_id' );
is( $cron_row->last_status, $fired->[0]{status}, 'last_status' );
is(
    scalar(
        @{ run_cmd( $root, 'cron.history', { name => 'uptime' } )->{rows} }
    ),
    1,
    'firing not in history'
);
is( run_cmd( $root, 'cron.show', { name => 'uptime' } )->{jobs}[0]{id},
    $cron_job->id, 'cron show jobs' );

# overlap
$make_due->();
$fired = $daemon->{cron}->fire_due;
like(
    $fired->[0]{status},
    qr/\Askipped, job \d+ is still pending\z/,
    'overlap skipped'
);
ok( !defined( $fired->[0]{job_id} ), 'no job when skipped' );
ok( $not_due->(),                    'skipped still moves next_run' );

run_cmd( $root, 'cron.edit', { name => 'uptime', allow_overlap => 1 } );
is(
    scalar(
        @{ run_cmd( $root, 'cron.history', { name => 'uptime' } )->{rows} }
    ),
    2,
    'edit in history'
);
$make_due->();
like(
    $daemon->{cron}->fire_due->[0]{status},
    qr/\Acreated job/,
    'allow_overlap fires'
);

# missed runs
run_cmd( $root, 'cron.edit', { name => 'uptime', catch_up => 0 } );
$make_due->(3600);
$fired = $daemon->{cron}->fire_due;
is(
    $fired->[0]{status},
    'skipped missed runs, catch_up is off',
    'missed runs skipped'
);
run_cmd( $root, 'cron.edit', { name => 'uptime', catch_up => 1 } );
$make_due->(3600);
$fired = $daemon->{cron}->fire_due;
like(
    $fired->[0]{status},
    qr/caught up after missed runs/,
    'missed runs caught up once'
);
is( scalar( @{ $daemon->{cron}->fire_due } ), 0, 'caught up only once' );

# no targets
run_cmd( $root, 'cron.edit',
    { name => 'uptime', instance_targets => ['nothing-*'] } );
$make_due->();
$fired = $daemon->{cron}->fire_due;
like( $fired->[0]{status}, qr/no targets matched/, 'no targets status' );
is( $schema->resultset('Job')->find( $fired->[0]{job_id} )->state,
    'no_targets', 'no targets job state' );

# disable, enable, rename
my $disabled =
  run_cmd( $root, 'cron.edit', { name => 'uptime', enabled => 0 } )->{row};
ok( !defined( $disabled->{next_run} ),       'disabled clears next_run' );
ok( !defined( $disabled->{next_run_local} ), 'disabled clears next_run_local' );
is( scalar( @{ $daemon->{cron}->fire_due } ), 0, 'disabled does not fire' );
ok(
    defined(
        run_cmd( $root, 'cron.edit', { name => 'uptime', enabled => 1 } )
          ->{row}{next_run}
    ),
    'enable sets next_run'
);
run_cmd(
    $root,
    'cron.edit',
    {
        name             => 'uptime',
        new_name         => 'uptime-check',
        instance_targets => ['web-0*']
    }
);
ok(
    scalar(
        @{ run_cmd( $root, 'cron.history', { name => 'uptime' } )->{rows} }
    ) > 2,
    'history by old name'
);
ok( !eval { run_cmd( $root, 'cron.edit', { name => 'uptime-check' } ); 1 },
    'edit with nothing refused' );

# cron.next
is(
    scalar(
        @{
            run_cmd( $ops, 'cron.next', { schedule => '@daily', count => 3 } )
              ->{times}
        }
    ),
    3,
    'cron.next needs no permission for a schedule'
);
ok( !eval { run_cmd( $ops, 'cron.next', { name => 'uptime-check' } ); 1 },
    'cron.next by name denied' );
ok(
    !eval {
        run_cmd( $root, 'cron.next', { schedule => '@daily', count => 0 } );
        1;
    },
    'cron.next bad count'
);

# ACL
ok( !eval { run_cmd( $ops, 'cron.list', {} ); 1 }, 'cron.list denied' );
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'cron.list',
        nss_groups => ['ops'],
        instances  => ['web-01']
    }
);
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'cron.create',
        nss_groups => ['ops'],
        instances  => ['web-01']
    }
);
is( scalar( @{ run_cmd( $ops, 'cron.list', {} )->{rows} } ),
    0, 'cron.list filtered by ACL' );
ok( !eval { run_cmd( $ops, 'cron.show', { name => 'uptime-check' } ); 1 },
    'cron.show out of scope denied' );
my %ops_cron = ( %cron_base, name => 'ops-uptime', schedule => '@hourly' );
ok( !eval { run_cmd( $ops, 'cron.create', \%ops_cron ); 1 },
    'cron.create out of scope denied' );
like( $EVAL_ERROR, qr/cron\.create/, 'cron.create denial names the permission' );
ok(
    !eval {
        run_cmd( $ops, 'cron.create',
            { %ops_cron, instance_targets => ['nothing-*'] } );
        1;
    },
    'cron.create matching nothing needs a unscoped entry'
);
ok(
    !eval {
        run_cmd(
            $ops,
            'cron.create',
            {
                %ops_cron,
                instance_targets => ['web-01'],
                job_type         => 'inventory',
                job_details      => {}
            }
        );
        1;
    },
    'cron.create needs job.create for the type'
);
like( $EVAL_ERROR, qr/job\.create\.inventory/,
    'job.create denial names the permission' );
run_cmd( $ops, 'cron.create', { %ops_cron, instance_targets => ['web-01'] } );
is( scalar( @{ run_cmd( $ops, 'cron.list', {} )->{rows} } ),
    1, 'cron.list in scope' );
ok(
    !eval {
        run_cmd( $ops, 'cron.edit', { name => 'ops-uptime', enabled => 0 } );
        1;
    },
    'cron.edit denied'
);
ok( !eval { run_cmd( $ops, 'cron.delete', { name => 'ops-uptime' } ); 1 },
    'cron.delete denied' );

# delete keeps the jobs
run_cmd( $root, 'cron.delete', { name => 'uptime-check' } );
ok(
    !defined( $schema->resultset('Cron')->find( { name => 'uptime-check' } ) ),
    'cron deleted'
);
$cron_job->discard_changes;
ok( !defined( $cron_job->cron_id ), 'job kept with cron_id cleared' );
ok(
    scalar(
        @{
            run_cmd( $root, 'cron.history', { name => 'uptime-check' } )->{rows}
        }
    ),
    'history after delete'
);
run_cmd( $root, 'cron.delete', { name => 'ops-uptime' } );

# templates
ok(
    !eval {
        run_cmd( $ops, 'template.create',
            { name => 'x', job_type => 'shell', job_details => { run => 'w' } }
        );
        1;
    },
    'template.create denied'
);
ok(
    !eval {
        run_cmd( $root, 'template.create',
            { name => 'x', job_type => 'shell' } );
        1;
    },
    'template details validated'
);
like( $EVAL_ERROR, qr/"run" is required/, 'template details error' );
my $tpl = run_cmd(
    $root,
    'template.create',
    {
        name          => 'web-uptime',
        job_type      => 'shell',
        job_details   => { run => 'uptime', env => { A => '1' } },
        group_targets => ['web'],
        run_timeout   => 60,
        description   => 'uptime on web',
    }
)->{row};
is( $tpl->{created_by}, 'nss:root', 'template created_by' );
ok(
    eval {
        run_cmd( $root, 'template.create',
            { name => 'no-targets', job_type => 'inventory' } );
        1;
    },
    'template without targets'
);
ok(
    !eval {
        run_cmd( $root, 'template.create',
            { name => 'web-uptime', job_type => 'inventory' } );
        1;
    },
    'duplicate template name refused'
);
ok( !eval { run_cmd( $ops, 'template.list', {} ); 1 }, 'template.list denied' );
is( scalar( @{ run_cmd( $root, 'template.list', {} )->{rows} } ),
    2, 'template list' );
ok(
    !eval {
        run_cmd( $root, 'template.edit',
            { name => 'web-uptime', job_type => 'script' } );
        1;
    },
    'template job type can not change'
);

# jobs from a template
my $tdry = run_cmd(
    $root,
    'job.create',
    {
        template    => 'web-uptime',
        job_details => { env => { B => '2' } },
        dry_run     => 1
    }
);
is( $tdry->{values}{template}, 'web-uptime', 'dry run names the template' );
is_deeply(
    $tdry->{values}{job_details},
    { run => 'uptime', env => { A => '1', B => '2' } },
    'dry run merges the template'
);
is( $tdry->{values}{run_timeout}, 60, 'dry run template values' );
is_deeply(
    $tdry->{targets},
    [ 'www:web:web-01', 'www:web:web-02' ],
    'dry run template targets'
);
my $tjob = run_cmd(
    $root,
    'job.create',
    {
        template         => 'web-uptime',
        instance_targets => ['web-01'],
        job_details      => { env => { B => '2' } }
    }
);
my $tjob_row = $schema->resultset('Job')->find( $tjob->{row}{id} );
is( $tjob_row->template_id, $tpl->{id},   'job template_id' );
is( $tjob_row->name,        'web-uptime', 'job name from template' );
is( $tjob_row->run_timeout, 60,           'job run_timeout from template' );
is_deeply(
    $tjob_row->job_details,
    { run => 'uptime', env => { A => '1', B => '2' } },
    'job details merged'
);
is_deeply( $tjob_row->group_targets, ['web'],
    'job group targets from template' );
is_deeply( $tjob_row->instance_targets,
    ['web-01'], 'job instance targets overridden' );
is( scalar( @{ $tjob->{tasks} } ), 1, 'job from template tasks' );
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { template => 'web-uptime', job_type => 'script' } );
        1;
    },
    'job type must match the template'
);
like( $EVAL_ERROR, qr/does not match the template/, 'job type mismatch error' );
ok( !eval { run_cmd( $root, 'job.create', { template => 'nope' } ); 1 },
    'unknown template' );
ok( !eval { run_cmd( $root, 'job.create', { template => 'no-targets' } ); 1 },
    'job still needs targets' );
ok( !eval { run_cmd( $ops, 'job.create', { template => 'web-uptime' } ); 1 },
    'template grants nothing extra' );
ok(
    eval {
        run_cmd( $ops, 'job.create',
            { template => 'web-uptime', instance_targets => ['web-01'] } );
        1;
    },
    'template job in scope'
);

# crons using a template
ok(
    !eval {
        run_cmd(
            $root,
            'cron.create',
            {
                name     => 'bad',
                schedule => '@hourly',
                template => 'web-uptime',
                job_type => 'inventory'
            }
        );
        1;
    },
    'cron job type must match the template'
);
my $tcron = run_cmd(
    $root,
    'cron.create',
    {
        name             => 'tpl-cron',
        schedule         => '@hourly',
        template         => 'web-uptime',
        instance_targets => ['web-0*']
    }
)->{row};
is( $tcron->{template}, 'web-uptime', 'cron template name' );
ok( !defined( $tcron->{job_type} ), 'cron job type left to the template' );
ok( !defined( $tcron->{run_timeout} ),
    'cron run_timeout left to the template' );
ok( !defined( $tcron->{job_details} ),
    'cron job details left to the template' );
my $tshow = run_cmd( $root, 'cron.show', { name => 'tpl-cron' } );
is( $tshow->{effective}{run_timeout}, 60,      'effective run_timeout' );
is( $tshow->{effective}{job_type},    'shell', 'effective job type' );
is_deeply( $tshow->{effective}{instance_targets},
    ['web-0*'], 'effective instance targets' );
my ($tlisted) = grep { $_->{name} eq 'tpl-cron' }
  @{ run_cmd( $root, 'cron.list', {} )->{rows} };
is( $tlisted->{job_type}, 'shell',      'cron list effective job type' );
is( $tlisted->{template}, 'web-uptime', 'cron list template' );
is_deeply( run_cmd( $root, 'template.show', { name => 'web-uptime' } )->{crons},
    ['tpl-cron'], 'template show crons' );

$schema->resultset('Cron')
  ->find( { name => 'tpl-cron' } )
  ->update( { next_run => \q{now() - interval '10 seconds'} } );
$fired = $daemon->{cron}->fire_due;
like( $fired->[0]{status}, qr/\Acreated job/, 'template cron fired' );
my $tcron_job = $schema->resultset('Job')->find( $fired->[0]{job_id} );
is( $tcron_job->template_id, $tpl->{id}, 'cron job template_id' );
is( $tcron_job->run_timeout, 60,         'cron job run_timeout from template' );
is( $tcron_job->job_details->{run}, 'uptime',
    'cron job details from template' );

run_cmd( $root, 'template.edit', { name => 'web-uptime', run_timeout => 120 } );
is(
    run_cmd( $root, 'cron.show', { name => 'tpl-cron' } )
      ->{effective}{run_timeout},
    120,
    'template used live'
);

run_cmd( $root, 'cron.edit', { name => 'tpl-cron', run_timeout => 5 } );
is(
    run_cmd( $root, 'cron.show', { name => 'tpl-cron' } )
      ->{effective}{run_timeout},
    5,
    'cron override'
);
run_cmd( $root, 'cron.edit', { name => 'tpl-cron', reset => ['run_timeout'] } );
is(
    run_cmd( $root, 'cron.show', { name => 'tpl-cron' } )
      ->{effective}{run_timeout},
    120,
    'reset to template'
);
ok(
    !eval {
        run_cmd( $root, 'cron.edit',
            { name => 'tpl-cron', reset => ['schedule'] } );
        1;
    },
    'bad reset field'
);

# edits that would break crons, and the ACL for them
run_cmd( $root, 'cron.create',
    { name => 'tpl-cron2', schedule => '@daily', template => 'web-uptime' } );
ok(
    !eval {
        run_cmd( $root, 'template.edit',
            { name => 'web-uptime', group_targets => [] } );
        1;
    },
    'template edit breaking a cron refused'
);
like( $EVAL_ERROR, qr/cron "tpl-cron2"/, 'broken cron named' );
run_cmd( $root, 'acl.create',
    { permission => 'template.edit', nss_groups => ['ops'] } );
ok(
    !eval {
        run_cmd( $ops, 'template.edit',
            { name => 'web-uptime', run_timeout => 30 } );
        1;
    },
    'template edit needs job.create for crons using it'
);
like( $EVAL_ERROR, qr/job\.create\.shell/, 'template edit denial names the permission' );
ok(
    eval {
        run_cmd( $ops, 'template.edit',
            { name => 'no-targets', description => 'ok' } );
        1;
    },
    'template edit with no crons'
);

# no longer using a template
my $detached =
  run_cmd( $root, 'cron.edit', { name => 'tpl-cron', template => undef } )
  ->{row};
ok( !defined( $detached->{template_id} ), 'template dropped' );
is( $detached->{job_type},    'shell', 'template values copied in, job type' );
is( $detached->{run_timeout}, 120, 'template values copied in, run_timeout' );
is_deeply( $detached->{group_targets},
    ['web'], 'template values copied in, targets' );
is_deeply(
    $detached->{job_details},
    { run => 'uptime', env => { A => '1' } },
    'template values copied in, details'
);
ok(
    !eval {
        run_cmd( $root, 'cron.edit',
            { name => 'tpl-cron', reset => ['note'] } );
        1;
    },
    'reset needs a template'
);
like( $EVAL_ERROR, qr/only for crons using a template/, 'reset error' );

# delete
ok(
    !eval { run_cmd( $root, 'template.delete', { name => 'web-uptime' } ); 1 },
    'template in use not deleted'
);
like( $EVAL_ERROR, qr/still used by the crons: tpl-cron2/, 'crons using it named' );
run_cmd( $root, 'cron.delete', { name => $_ } )
  foreach (qw(tpl-cron tpl-cron2));
run_cmd( $root, 'template.delete', { name => 'web-uptime' } );
$tjob_row->discard_changes;
ok( !defined( $tjob_row->template_id ), 'job kept with template_id cleared' );
ok(
    scalar(
        @{
            run_cmd( $root, 'template.history', { name => 'web-uptime' } )
              ->{rows}
        }
    ) >= 2,
    'template history after delete'
);

# streaming output
# Returns the status code of a WebSocket handshake that is expected to be
# refused.
sub ws_refused {
    my ($path) = @_;
    my $tx = $t->ua->build_websocket_tx( $path => \%auth_new );
    $t->ua->start($tx);
    return $tx->res->code;
}
my $plain_job = run_cmd(
    $root,
    'job.create',
    {
        job_type         => 'shell',
        job_details      => { run => 'w' },
        instance_targets => ['web-01']
    }
);
my $plain_task = $plain_job->{tasks}[0]{id};
$t->post_ok( "/api/v1/task/$plain_task/pickup" => \%auth_new )
  ->status_is(200)
  ->json_is( '/stream' => JSON::false() );
is( ws_refused("/api/v1/task/$plain_task/stream"),
    403, 'stream refused unless the job asked' );
$t->post_ok( "/api/v1/task/$plain_task/finish" => \%auth_new => form =>
      { state => 'ok', exit => 0 } )->status_is(200);

my $stream_job = run_cmd(
    $root,
    'job.create',
    {
        job_type         => 'shell',
        job_details      => { run => 'w' },
        instance_targets => ['web-01'],
        stream           => JSON::true()
    }
);
is( $schema->resultset('Job')->find( $stream_job->{row}{id} )->stream,
    1, 'job stream flag' );
my $stream_task = $stream_job->{tasks}[0]{id};
is( ws_refused("/api/v1/task/$stream_task/stream"),
    409, 'stream refused before pickup' );

my $out = run_cmd( $root, 'task.output', { id => $stream_task } );
is( $out->{done}, 0,  'output of a pending task is not done' );
is( $out->{data}, '', 'output of a pending task is empty' );

$t->post_ok( "/api/v1/task/$stream_task/pickup" => \%auth_new )
  ->status_is(200)
  ->json_is( '/stream' => JSON::true() );
$t->websocket_ok( "/api/v1/task/$stream_task/stream" => \%auth_new )
  ->or( sub { diag( $t->tx->res->code . ' ' . $t->tx->res->body ) } )
  ->message_ok->json_message_is(
    '/have' => { stdout => 0, stderr => 0, combined => 0 } );
is( ws_refused("/api/v1/task/$stream_task/stream"), 409,
    'one stream per task' );

$t->send_ok(
    {
        json => {
            stream => 'stdout',
            offset => 0,
            data   => MIME::Base64::encode_base64( "line one\n", '' )
        }
    }
);
$t->send_ok(
    {
        json => {
            stream => 'combined',
            offset => 0,
            data   => MIME::Base64::encode_base64( "line one\n", '' )
        }
    }
);
$t->send_ok(
    {
        json => {
            stream => 'stdout',
            offset => 3,
            data   => MIME::Base64::encode_base64( 'oops', '' )
        }
    }
)->message_ok->json_message_is(
    '/have/stdout' => 9,
    'wrong offset gets a resync'
);
$t->send_ok(
    {
        json => {
            stream => 'stdout',
            offset => 9,
            data   => MIME::Base64::encode_base64( "line two\n", '' )
        }
    }
);

# the daemon reads the same files, so poll until the writes land
my $streamed;
foreach ( 1 .. 50 ) {
    $streamed = run_cmd( $root, 'task.output',
        { id => $stream_task, stream => 'stdout' } );
    last if $streamed->{size} >= 18;
    Mojo::IOLoop->one_tick;
}
is(
    MIME::Base64::decode_base64( $streamed->{data} ),
    "line one\nline two\n",
    'streamed output readable'
);
is( $streamed->{done}, 0, 'still running' );
my $part = run_cmd( $root, 'task.output',
    { id => $stream_task, stream => 'stdout', offset => 5, length => 3 } );
is( MIME::Base64::decode_base64( $part->{data} ), 'one', 'offset and length' );
is( $part->{size},                                18,    'size' );

$t->finish_ok(1000);
$t->app->dn->config->{max_upload} = 20;
$t->websocket_ok( "/api/v1/task/$stream_task/stream" => \%auth_new )
  ->message_ok;
$t->send_ok(
    {
        json => {
            stream => 'stdout',
            offset => 18,
            data   => MIME::Base64::encode_base64( 'too much', '' )
        }
    }
)->message_ok->json_message_is( '/stop' => 'max_upload reached' )
  ->finished_ok(1000);
$t->app->dn->config->{max_upload} = 268435456;

$t->websocket_ok( "/api/v1/task/$stream_task/stream" => \%auth_new )
  ->message_ok->json_message_is(
    '/have' => { stdout => 18, stderr => 0, combined => 9 },
    'reconnect resumes'
  );
$t->send_ok( { json => { stream => 'bogus', offset => 0, data => '' } } )
  ->message_ok->json_message_is( '/stop' => 'bad message' )->finished_ok(1000);

$t->post_ok(
    "/api/v1/task/$stream_task/finish" => \%auth_new => form => {
        state  => 'ok',
        exit   => 0,
        stdout => {
            content  => "line one\nline two\nline three\n",
            filename => 'stdout'
        },
        combined => {
            content  => "line one\nline two\nline three\n",
            filename => 'combined'
        },
    }
)->status_is(200);
my $final =
  run_cmd( $root, 'task.output', { id => $stream_task, stream => 'stdout' } );
is(
    MIME::Base64::decode_base64( $final->{data} ),
    "line one\nline two\nline three\n",
    'upload replaces streamed output'
);
is( $final->{done}, 1, 'done after finish' );
ok(
    !eval {
        run_cmd( $root, 'task.output',
            { id => $stream_task, stream => 'stderr' } );
        1;
    },
    'no stderr uploaded, none kept'
);
is( ws_refused("/api/v1/task/$stream_task/stream"),
    409, 'no stream after finish' );

# stream flag through templates and crons
run_cmd(
    $root,
    'template.create',
    {
        name             => 'streamy',
        job_type         => 'shell',
        job_details      => { run => 'w' },
        stream           => 1,
        instance_targets => ['web-01']
    }
);
my $from_template = run_cmd( $root, 'job.create', { template => 'streamy' } );
is( $schema->resultset('Job')->find( $from_template->{row}{id} )->stream,
    1, 'stream from template' );
my $not_streamy = run_cmd( $root, 'job.create',
    { template => 'streamy', stream => JSON::false() } );
is( $schema->resultset('Job')->find( $not_streamy->{row}{id} )->stream,
    0, 'stream overridden' );
run_cmd( $root, 'cron.create',
    { name => 'streamy-cron', schedule => '@daily', template => 'streamy' } );
is(
    run_cmd( $root, 'cron.show', { name => 'streamy-cron' } )
      ->{effective}{stream},
    1,
    'cron stream from template'
);
run_cmd( $root, 'cron.delete',     { name => 'streamy-cron' } );
run_cmd( $root, 'template.delete', { name => 'streamy' } );
run_cmd( $root, 'job.cancel',      { id   => $_->{row}{id} } )
  foreach ( $from_template, $not_streamy );

# sneck and compliance
# Builds a sneck cache. Takes hash refs of check names to exit codes or
# hash refs of extra fields.
sub sneck_cache {
    my ( $checks, $compliance ) = @_;
    my %data = (
        time       => time,
        hostname   => 'web-01',
        checks     => {},
        debugs     => { info => { exit => 0, output => 'x' } },
        compliance => {}
    );
    foreach my $name ( keys( %{$checks} ) ) {
        my $item = { exit => $checks->{$name} };
        if ( ref( $checks->{$name} ) ) {
            $item = $checks->{$name};
        }
        $data{checks}{$name} = {
            output   => $name . ' output ' . rand(),
            ran      => '/bin/check_' . $name,
            run_time => 0.01,
            %{$item}
        };
    }
    foreach my $name ( keys( %{$compliance} ) ) {
        my $item = { exit => $compliance->{$name} };
        if ( ref( $compliance->{$name} ) ) {
            $item = $compliance->{$name};
        }
        $data{compliance}{$name} = {
            output   => $name . ' output ' . rand(),
            ran      => '/bin/comply_' . $name,
            run_time => 0.02,
            last_ran => time,
            cached   => 0,
            waived   => 0,
            %{$item}
        };
    } ## end foreach my $name ( keys( %{$compliance} ) )
    return { version => 1, error => 0, errorString => '', data => \%data };
} ## end sub sneck_cache

my %compliance = (
    ssh_no_root => {
        exit      => 0,
        control   => 'CIS-5.2.10',
        framework => 'CIS',
        severity  => 'high'
    },
    telnet_off => {
        exit      => 2,
        control   => 'CIS-2.2.18',
        framework => 'CIS',
        severity  => 'medium'
    },
    pkg_vulns    => { exit => 1, control => 'VULN-1', severity => 'high' },
    legacy_thing => {
        exit         => 2,
        control      => 'LEG-1',
        framework    => 'CIS',
        waived       => 1,
        waived_until => '2099-12-31',
        waiver       => 'old box'
    },
    broken => {
        exit      => -1,
        error     => 'timed out',
        control   => 'CIS-9.9',
        framework => 'CIS'
    },
);
$t->post_ok(
    '/api/v1/sneck' => \%auth_new => json => { version => 9, data => {} } )
  ->status_is(400);
$t->post_ok( '/api/v1/sneck' => \%auth_new => json =>
      sneck_cache( { http => 0, disk => 2 }, \%compliance ) )
  ->status_is(200)
  ->json_is( '/changes/checks/added'     => 2 )
  ->json_is( '/changes/compliance/added' => 5 );

my $web01 =
  $schema->resultset('Instance')->search( { 'me.name' => 'web-01' } )->single;
my $status =
  $schema->resultset('SneckStatus')->find( { instance_id => $web01->id } );
is( $status->ok,                 1, 'sneck ok count' );
is( $status->critical,           1, 'sneck critical count' );
is( $status->alert,              1, 'sneck alert' );
is( $status->compliance_ok,      1, 'compliance ok count' );
is( $status->compliance_waived,  1, 'compliance waived by sneck' );
is( $status->compliance_errored, 1, 'compliance errored' );
cmp_ok( $status->compliance_score, '==', 25,
    'compliance score, 1 of 4 scored' );
is( $schema->resultset('SneckCheck')->search( { name => 'info' } )->count,
    0, 'debug checks not stored' );
my $legacy = $schema->resultset('ComplianceResult')
  ->find( { instance_id => $web01->id, name => 'legacy_thing' } );
is( $legacy->waived_by,    'sneck',      'sneck waiver kept' );
is( $legacy->waived_until, '2099-12-31', 'sneck waiver date' );
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'broken' } )
      ->state,
    'errored',
    'exit -1 is errored'
);

my $scores_before = $schema->resultset('ComplianceScore')->count;
is( $scores_before, 2, 'score snapshots, overall and CIS' );

# same states, new output, is not a change
my $check_history  = $schema->resultset('SneckCheckHistory')->count;
my $result_history = $schema->resultset('ComplianceResultHistory')->count;
$t->post_ok( '/api/v1/sneck' => \%auth_new => json =>
      sneck_cache( { http => 0, disk => 2 }, \%compliance ) )
  ->status_is(200)
  ->json_is( '/changes/checks/unchanged'     => 2 )
  ->json_is( '/changes/compliance/unchanged' => 5 );
is( $schema->resultset('SneckCheckHistory')->count,
    $check_history, 'output change alone not in check history' );
is( $schema->resultset('ComplianceResultHistory')->count,
    $result_history, 'output change alone not in result history' );
is( $schema->resultset('ComplianceScore')->count,
    $scores_before, 'no snapshot when nothing changed' );
like(
    $schema->resultset('SneckCheck')
      ->find( { instance_id => $web01->id, name => 'disk' } )
      ->output,
    qr/disk output/,
    'output still updated'
);

# a state change is recorded, along with the output at the time
$t->post_ok(
    '/api/v1/sneck' => \%auth_new => json => sneck_cache(
        { http => 0, disk => { exit => 0, output => 'disk fine' } },
        \%compliance
    )
)->status_is(200)->json_is( '/changes/checks/changed' => 1 );
my $disk_history = run_cmd( $root, 'sneck.history',
    { name => 'www:web:web-01', check => 'disk' } )->{rows};
is( scalar( @{$disk_history} ),
    2, 'check history has the create and the state change' );
is( $disk_history->[-1]{new}{output},
    'disk fine', 'history row has the output at the change' );
is( $disk_history->[-1]{check}, 'disk', 'history row names the check' );
is(
    $schema->resultset('SneckStatus')
      ->find( { instance_id => $web01->id } )
      ->alert,
    0,
    'alert cleared'
);

# removed checks
$t->post_ok( '/api/v1/sneck' => \%auth_new => json =>
      sneck_cache( { http => 0 }, \%compliance ) )
  ->status_is(200)
  ->json_is( '/changes/checks/removed' => 1 );
is(
    scalar(
        @{
            run_cmd( $root, 'sneck.show', { name => 'www:web:web-01' } )
              ->{checks}
        }
    ),
    1,
    'removed check hidden'
);
is(
    scalar(
        @{
            run_cmd(
                $root, 'sneck.show',
                { name => 'www:web:web-01', removed => 1 }
            )->{checks}
        }
    ),
    2,
    'removed check shown with removed'
);

# queries
my $sneck_list = run_cmd( $root, 'sneck.list', {} )->{rows};
is( scalar( @{$sneck_list} ),    1,                'sneck list' );
is( $sneck_list->[0]{full_name}, 'www:web:web-01', 'sneck list full name' );
is( $sneck_list->[0]{stale},     0,                'not stale' );
is( scalar( @{ run_cmd( $root, 'sneck.failing', {} )->{rows} } ),
    0, 'nothing failing' );
my $failing = run_cmd( $root, 'compliance.failing', {} )->{rows};
is_deeply(
    [ map { $_->{name} } @{$failing} ],
    [ 'broken', 'pkg_vulns', 'telnet_off' ],
    'compliance failing'
);
is_deeply(
    [
        map { $_->{name} } @{
            run_cmd( $root, 'compliance.failing', { severity => 'high' } )
              ->{rows}
        }
    ],
    ['pkg_vulns'],
    'failing by severity'
);
my $summary = run_cmd( $root, 'compliance.summary', {} );
is( $summary->{overall}{score},         25,    'summary score' );
is( $summary->{frameworks}{CIS}{score}, 33.33, 'summary framework score' );
is( $summary->{instances},              1,     'summary instances' );
is(
    run_cmd( $root, 'compliance.list', { framework => 'CIS' } )
      ->{rows}[0]{critical},
    1,
    'list by framework'
);
my $control =
  run_cmd( $root, 'compliance.control', { control => 'CIS-2.2.18' } );
is( $control->{rows}[0]{state},   'critical', 'control result' );
is( $control->{counts}{critical}, 1,          'control counts' );
is( scalar( @{ run_cmd( $root, 'compliance.control', { control => 'CIS-2.2.18', framework => 'CIS' } )->{rows} } ),
    1, 'control within its framework' );
is( scalar( @{ run_cmd( $root, 'compliance.control', { control => 'CIS-2.2.18', framework => 'STIG' } )->{rows} } ),
    0, 'control limited by framework' );
is(
    scalar(
        @{
            run_cmd( $root, 'compliance.show', { name => 'www:web:web-01' } )
              ->{results}
        }
    ),
    5,
    'compliance show'
);
ok( !eval { run_cmd( $ops, 'compliance.list', {} ); 1 },
    'compliance.list denied' );
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'compliance.list',
        nss_groups => ['ops'],
        instances  => ['web-02']
    }
);
is( scalar( @{ run_cmd( $ops, 'compliance.failing', {} )->{rows} } ),
    0, 'compliance filtered by ACL' );
ok(
    !eval {
        run_cmd( $ops, 'compliance.show', { name => 'www:web:web-01' } );
        1;
    },
    'compliance show out of scope'
);

# central waivers
ok(
    !eval {
        run_cmd( $root, 'waiver.create',
            { description => 'x', until => '2099-01-01' } );
        1;
    },
    'waiver needs a check or control'
);
like( $EVAL_ERROR, qr/at least one check or control/, 'waiver error' );
ok(
    !eval {
        run_cmd( $root, 'waiver.create',
            { controls => ['CIS-2.2.18'], until => '2099-01-01' } );
        1;
    },
    'waiver needs a description'
);
ok(
    !eval {
        run_cmd(
            $root,
            'waiver.create',
            {
                description => 'x',
                controls    => ['CIS-2.2.18'],
                until       => '2000-01-01'
            }
        );
        1;
    },
    'waiver until must be in the future'
);
ok(
    !eval {
        run_cmd(
            $root,
            'waiver.create',
            {
                description => 'x',
                controls    => ['CIS-2.2.18'],
                until       => 'whenever'
            }
        );
        1;
    },
    'waiver until must be a time'
);
my $waiver = run_cmd(
    $root,
    'waiver.create',
    {
        description => 'telnet needed, ticket 99',
        controls    => ['CIS-2.2.*'],
        instances   => ['web-0*'],
        until       => '2099-01-01'
    }
);
is( $waiver->{changed}, 1, 'waiver applied to existing results' );
like(
    $waiver->{row}{until},
    qr/\A2099-01-01 23:59:59/,
    'a bare date runs through the end of that day'
);
is( $waiver->{row}{waiving}, 1, 'waiver waiving count' );
my $telnet = $schema->resultset('ComplianceResult')
  ->find( { instance_id => $web01->id, name => 'telnet_off' } );
is( $telnet->waived_by, 'central',          'waived centrally' );
is( $telnet->waiver_id, $waiver->{row}{id}, 'waiver id' );
cmp_ok(
    $schema->resultset('SneckStatus')
      ->find( { instance_id => $web01->id } )
      ->compliance_score,
    '==', 33.33, 'score updated by waiver'
);
is(
    $schema->resultset('ComplianceScore')->count,
    $scores_before + 2,
    'snapshots for the waiver change'
);
is_deeply(
    [
        map { $_->{name} }
          @{ run_cmd( $root, 'compliance.failing', {} )->{rows} }
    ],
    [ 'broken', 'pkg_vulns' ],
    'waived not failing'
);
my $waived = run_cmd( $root, 'compliance.waived', {} )->{rows};
is( scalar( @{$waived} ), 2, 'waived lists sneck and central' );
my ($central) = grep { $_->{waived_by} eq 'central' } @{$waived};
is( $central->{reason}, 'telnet needed, ticket 99', 'central waiver reason' );
is(
    scalar(
        @{ run_cmd( $root, 'compliance.waived', { expiring => 30 } )->{rows} }
    ),
    0,
    'none expiring soon'
);
ok(
    scalar(
        @{
            run_cmd( $root, 'compliance.history',
                { name => 'www:web:web-01', check => 'telnet_off' } )->{rows}
        }
    ) >= 2,
    'waiver change in result history'
);

# waivers apply to new results, never to errored, and sneck waivers win
run_cmd( $root, 'waiver.create',
    { description => 'all of it', checks => ['*'], until => '2099-01-01' } );
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'broken' } )
      ->waived_by,
    undef,
    'errored never waived'
);
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'legacy_thing' } )
      ->waived_by,
    'sneck',
    'sneck waiver kept over central'
);
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'telnet_off' } )
      ->waiver_id,
    $waiver->{row}{id},
    'oldest waiver wins'
);
$t->post_ok( '/api/v1/sneck' => \%auth_new => json =>
      sneck_cache( { http => 0 }, { %compliance, new_one => { exit => 1 } } ) )
  ->status_is(200);
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'new_one' } )
      ->waived_by,
    'central',
    'waiver applied to a new result'
);

# expiry via the sweeper
$schema->resultset('ComplianceWaiver')
  ->update( { until => \q{now() - interval '1 second'} } );
ok( $daemon->{sneck}->expire_waivers > 0, 'expired waivers cleared' );
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'telnet_off' } )
      ->waived_by,
    undef,
    'no longer waived'
);
is( scalar( @{ run_cmd( $root, 'waiver.list', {} )->{rows} } ),
    0, 'expired waivers hidden' );
is( scalar( @{ run_cmd( $root, 'waiver.list', { expired => 1 } )->{rows} } ),
    2, 'expired waivers listed' );
is( run_cmd( $root, 'waiver.list', { expired => 1 } )->{rows}[0]{expired},
    1, 'expired flag' );

# waivers follow secondary group changes and slug or group renames
{
    my $telnet_waived_by = sub {
        return $schema->resultset('ComplianceResult')
          ->find( { instance_id => $web01->id, name => 'telnet_off' } )
          ->waived_by;
    };
    run_cmd( $root, 'group.create', { name => 'exempt' } );
    my $group_waiver = run_cmd( $root, 'waiver.create',
        { description => 'exempt hosts', checks => ['telnet_off'], groups => ['exempt'], until => '2099-01-01' } );
    is( $telnet_waived_by->(), undef, 'not in the waiver\'s group' );
    run_cmd( $root, 'instance.edit', { name => 'www:web:web-01', add_groups => ['exempt'] } );
    is( $telnet_waived_by->(), 'central', 'waived once the group is added' );
    run_cmd( $root, 'group.edit', { name => 'exempt', new_name => 'exempt2' } );
    is( $telnet_waived_by->(), undef, 'not once a secondary group is renamed out of it' );
    run_cmd( $root, 'group.edit', { name => 'exempt2', new_name => 'exempt' } );
    is( $telnet_waived_by->(), 'central', 'waived again when renamed back' );
    run_cmd( $root, 'instance.edit', { name => 'www:web:web-01', remove_groups => ['exempt'] } );
    is( $telnet_waived_by->(), undef, 'not once the group is removed' );
    run_cmd( $root, 'waiver.edit', { id => $group_waiver->{row}{id}, groups => [], slugs => ['www'] } );
    is( $telnet_waived_by->(), 'central', 'a slug waiver' );
    run_cmd( $root, 'slug.edit', { name => 'www', new_name => 'www2' } );
    is( $telnet_waived_by->(), undef, 'not once the slug is renamed' );
    run_cmd( $root, 'slug.edit', { name => 'www2', new_name => 'www' } );
    is( $telnet_waived_by->(), 'central', 'waived again when renamed back' );
    run_cmd( $root, 'waiver.delete', { id => $group_waiver->{row}{id} } );
    run_cmd( $root, 'group.delete', { name => 'exempt' } );
}

# waiver ACL, edit, delete
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'waiver.create',
        nss_groups => ['ops'],
        instances  => ['web-02']
    }
);
ok(
    !eval {
        run_cmd( $ops, 'waiver.create',
            { description => 'x', checks => ['a'], until => '2099-01-01' } );
        1;
    },
    'waiver for every instance needs unscoped'
);
ok(
    eval {
        run_cmd(
            $ops,
            'waiver.create',
            {
                description => 'x',
                checks      => ['a'],
                instances   => ['web-02'],
                until       => '2099-01-01'
            }
        );
        1;
    },
    'waiver in scope'
);
ok(
    !eval {
        run_cmd( $ops, 'waiver.edit',
            { id => $waiver->{row}{id}, until => '2099-02-01' } );
        1;
    },
    'waiver.edit denied'
);
my $edited = run_cmd( $root, 'waiver.edit',
    { id => $waiver->{row}{id}, until => '2099-02-01' } );
is( $edited->{changed}, 1, 'extending a expired waiver applies it again' );
is(
    scalar(
        @{
            run_cmd( $root, 'waiver.history', { id => $waiver->{row}{id} } )
              ->{rows}
        }
    ),
    3,
    'waiver history'
);
run_cmd( $root, 'waiver.delete', { id => $waiver->{row}{id} } );
is(
    $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'telnet_off' } )
      ->waived_by,
    undef,
    'deleting a waiver unwaives'
);

my $scores =
  run_cmd( $root, 'compliance.scores', { name => 'www:web:web-01' } )->{rows};
ok( scalar( @{$scores} ) >= 3,            'overall score snapshots' );
ok( $scores->[0]{id} < $scores->[-1]{id}, 'scores oldest first' );
is(
    scalar(
        @{
            run_cmd( $root, 'compliance.scores',
                { name => 'www:web:web-01', framework => 'CIS' } )->{rows}
        }
    ) > 0,
    1,
    'framework score snapshots'
);

# sneck_fetch jobs are stored too
my $fetch = run_cmd( $root, 'job.create',
    { job_type => 'sneck_fetch', instance_targets => ['web-01'] } );
$t->post_ok( "/api/v1/task/$fetch->{tasks}[0]{id}/pickup" => \%auth_new )
  ->status_is(200);
$t->post_ok(
    "/api/v1/task/$fetch->{tasks}[0]{id}/finish" => \%auth_new => form => {
        state  => 'ok',
        exit   => 0,
        stdout => {
            content  => JSON->new->encode( sneck_cache( { http => 2 }, {} ) ),
            filename => 'stdout'
        },
    }
)->status_is(200);
is(
    $schema->resultset('SneckCheck')
      ->find( { instance_id => $web01->id, name => 'http' } )
      ->state,
    'critical',
    'sneck_fetch stored'
);
is(
    $schema->resultset('ComplianceResult')
      ->search( { instance_id => $web01->id, present => 1 } )
      ->count,
    0,
    'compliance removed'
);
$fetch = run_cmd( $root, 'job.create',
    { job_type => 'sneck_fetch', instance_targets => ['web-01'] } );
$t->post_ok( "/api/v1/task/$fetch->{tasks}[0]{id}/pickup" => \%auth_new )
  ->status_is(200);
$t->post_ok(
    "/api/v1/task/$fetch->{tasks}[0]{id}/finish" => \%auth_new => form => {
        state  => 'ok',
        exit   => 0,
        stdout => { content => 'nope', filename => 'stdout' }
    }
)->status_is(200);
is( $schema->resultset('Task')->find( $fetch->{tasks}[0]{id} )->state,
    'errored', 'bad sneck cache is errored' );

# OS, OS release, and kernel targets
my %debian = (
    %report,
    system => {
        %{ $report{system} },
        os         => 'linux',
        os_release => 'Debian GNU/Linux 13 (trixie)',
        kernel     => '6.12.48+deb13-amd64',
    }
);
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%debian )
  ->status_is(200);

my $os_job = run_cmd( $root, 'job.create',
    { job_type => 'sneck_fetch', os_targets => ['linux'] } );
is_deeply( [ map { $_->{full_name} } @{ $os_job->{tasks} } ],
    ['www:web:web-01'], 'OS target alone' );
is_deeply( $os_job->{row}{os_targets}, ['linux'], 'OS targets stored' );
$os_job = run_cmd(
    $root,
    'job.create',
    {
        job_type           => 'sneck_fetch',
        slug_targets       => ['www'],
        os_release_targets => ['Debian GNU/Linux 13 (trixie)']
    }
);
is( scalar( @{ $os_job->{tasks} } ),
    1, 'whole OS release, instances without inventory left out' );
$os_job = run_cmd(
    $root,
    'job.create',
    {
        job_type           => 'sneck_fetch',
        kernel_targets     => ['/^6\.12\./'],
        os_release_targets => ['FreeBSD*']
    }
);
is( $os_job->{row}{state}, 'no_targets', 'every kind must match' );
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { job_type => 'sneck_fetch', os_targets => 'linux' } );
        1;
    },
    'OS targets must be a array'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { job_type => 'sneck_fetch', os_release_targets => ['/(/'] } );
        1;
    },
    'bad OS release regex'
);

run_cmd(
    $root,
    'template.create',
    {
        name               => 'debian-fetch',
        job_type           => 'sneck_fetch',
        os_release_targets => ['Debian GNU/Linux 13*'],
    }
);
is(
    scalar(
        @{
            run_cmd( $root, 'job.create', { template => 'debian-fetch' } )
              ->{tasks}
        }
    ),
    1,
    'OS release target from a template'
);
is(
    run_cmd( $root, 'job.create',
        { template => 'debian-fetch', kernel_targets => ['5.*'] } )
      ->{row}{state},
    'no_targets',
    'kernel target added to a template'
);

run_cmd(
    $root,
    'cron.create',
    {
        name       => 'linux-fetch',
        schedule   => '@daily',
        job_type   => 'sneck_fetch',
        os_targets => ['linux']
    }
);
is_deeply( run_cmd( $root, 'cron.show', { name => 'linux-fetch' } )->{targets},
    ['www:web:web-01'], 'cron OS target' );
run_cmd( $root, 'cron.create',
    { name => 'debian-cron', schedule => '@daily', template => 'debian-fetch' }
);
is_deeply( run_cmd( $root, 'cron.show', { name => 'debian-cron' } )->{targets},
    ['www:web:web-01'], 'cron OS release target from a template' );
run_cmd( $root, 'cron.edit',
    { name => 'debian-cron', os_targets => ['freebsd'] } );
is_deeply( run_cmd( $root, 'cron.show', { name => 'debian-cron' } )->{targets},
    [], 'cron OS override' );
run_cmd( $root, 'cron.edit',
    { name => 'debian-cron', reset => ['os_targets'] } );
is_deeply( run_cmd( $root, 'cron.show', { name => 'debian-cron' } )->{targets},
    ['www:web:web-01'], 'cron OS reset' );

# waivers by OS, worked out again when the inventory changes
$t->post_ok( '/api/v1/sneck' => \%auth_new => json =>
      sneck_cache( {}, { telnet_off => $compliance{telnet_off} } ) )
  ->status_is(200);
my $telnet_result = sub {
    return $schema->resultset('ComplianceResult')
      ->find( { instance_id => $web01->id, name => 'telnet_off' } );
};
my $os_waiver = run_cmd(
    $root,
    'waiver.create',
    {
        description => 'old FreeBSD boxes',
        checks      => ['telnet_off'],
        os          => ['freebsd'],
        until       => '2099-01-01'
    }
);
is( $os_waiver->{changed},         0,     'OS waiver does not match linux' );
is( $telnet_result->()->waived_by, undef, 'not waived on linux' );
ok(
    eval {
        run_cmd(
            $root,
            'waiver.edit',
            {
                id          => $os_waiver->{row}{id},
                os_releases => ['FreeBSD 14.3-RELEASE*']
            }
        );
        1;
    },
    'waiver OS release as text'
);
$t->post_ok(
    '/api/v1/inventory' => \%auth_new => json => {
        %report,
        system => {
            %{ $report{system} },
            os         => 'freebsd',
            os_release => 'FreeBSD 14.3-RELEASE-p4',
            kernel     => '14.3-RELEASE-p2'
        }
    }
)->status_is(200);
is(
    $telnet_result->()->waiver_id,
    $os_waiver->{row}{id},
    'waived once the inventory says FreeBSD'
);
$t->post_ok( '/api/v1/inventory' => \%auth_new => json => \%debian )
  ->status_is(200);
is( $telnet_result->()->waived_by, undef, 'unwaived once back on linux' );
run_cmd( $root, 'waiver.delete', { id => $os_waiver->{row}{id} } );

# OS filters on inventory, sneck, and compliance
my $names = sub {
    return [ map { $_->{full_name} } @{ $_[0]{rows} } ];
};
is_deeply(
    $names->(
        run_cmd(
            $root, 'inventory.list', { type => 'system', os => ['linux'] }
        )
    ),
    ['www:web:web-01'],
    'inventory.list by OS'
);
is_deeply(
    $names->(
        run_cmd(
            $root,
            'inventory.list',
            {
                type        => 'system',
                os_releases => ['Debian GNU/Linux 13 (trixie)']
            }
        )
    ),
    ['www:web:web-01'],
    'inventory.list by whole OS release'
);
is_deeply(
    run_cmd( $root, 'inventory.list', { type => 'system', os => ['freebsd'] } )
      ->{rows},
    [],
    'inventory.list other OS'
);
is_deeply(
    $names->( run_cmd( $root, 'sneck.list', { kernels => ['6.12.*'] } ) ),
    ['www:web:web-01'], 'sneck.list by kernel' );
is_deeply(
    run_cmd( $root, 'sneck.list', { slugs => ['www'], kernels => ['14.*'] } )
      ->{rows},
    [],
    'sneck.list other kernel'
);
is_deeply( $names->( run_cmd( $root, 'compliance.list', { os => ['linux'] } ) ),
    ['www:web:web-01'], 'compliance.list by OS' );
is_deeply( run_cmd( $root, 'compliance.list', { os => ['freebsd'] } )->{rows},
    [], 'compliance.list other OS' );
is(
    run_cmd( $root, 'compliance.summary', { os_releases => ['FreeBSD*'] } )
      ->{instances},
    0,
    'compliance.summary by OS release'
);
ok( !eval { run_cmd( $root, 'sneck.list', { os_releases => ['/(/'] } ); 1 },
    'bad OS release filter' );
ok( !eval { run_cmd( $root, 'compliance.list', { os => 'linux' } ); 1 },
    'OS filter must be a array' );
is_deeply( $names->( run_cmd( $root, 'instance.list', { os => ['linux'] } ) ),
    ['www:web:web-01'], 'instance.list by OS' );
is_deeply(
    $names->( run_cmd( $root, 'instance.list', { slugs => ['www'] } ) ),
    [ 'www:web:web-01', 'www:web:web-02' ],
    'instance.list without OS filter'
);
is_deeply( run_cmd( $root, 'instance.list', { kernels => ['14.*'] } )->{rows},
    [], 'instance.list other kernel' );
ok(
    !eval { run_cmd( $root, 'instance.list', { os_releases => ['/(/'] } ); 1 },
    'instance.list bad OS release filter'
);

# offline agents
$schema->resultset('Instance')
  ->search( { name     => 'web-01' } )
  ->update( { lastseen => \'now()' } );
$schema->resultset('Instance')
  ->search( { name     => 'web-02' } )
  ->update( { lastseen => \q{now() - interval '2 hours'} } );
my %seen = map { $_->{full_name} => $_ }
  @{ run_cmd( $root, 'instance.list', { slugs => ['www'] } )->{rows} };
is( $seen{'www:web:web-01'}{status}, 'online',  'polled instance online' );
is( $seen{'www:web:web-02'}{status}, 'offline', 'quiet instance offline' );
ok( $seen{'www:web:web-02'}{seen_ago} >= 7200, 'seen_ago' );
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{status},
    'offline',
    'instance.show status'
);
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list',
            { slugs => ['www'], offline => JSON::true() }
        )
    ),
    ['www:web:web-02'],
    'instance.list offline'
);
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list',
            { slugs => ['www'], offline => JSON::false() }
        )
    ),
    ['www:web:web-01'],
    'instance.list online'
);
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list', { slugs => ['www'], not_seen => 3600 }
        )
    ),
    ['www:web:web-02'],
    'instance.list not_seen'
);
is_deeply(
    run_cmd( $root, 'instance.list', { slugs => ['www'], not_seen => 86400 } )
      ->{rows},
    [],
    'instance.list not_seen longer'
);
ok( !eval { run_cmd( $root, 'instance.list', { not_seen => '2h' } ); 1 },
    'not_seen must be seconds' );

# needs reboot
my $web_01_id =
  $schema->resultset('Instance')->find( { name => 'web-01' } )->id;
$schema->resultset('InvAreaSystem')
  ->search( { instance_id     => $web_01_id } )
  ->update( { reboot_required => 1 } );
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list',
            { slugs => ['www'], needs_reboot => JSON::true() }
        )
    ),
    ['www:web:web-01'],
    'instance.list needs_reboot'
);
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list',
            { slugs => ['www'], needs_reboot => JSON::false() }
        )
    ),
    ['www:web:web-02'],
    'instance.list not needs_reboot'
);
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )
      ->{row}{reboot_required},
    1,
    'instance.show reboot_required'
);
my $reboot_dry = run_cmd(
    $root,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'x' },
        slug_targets => ['www'],
        needs_reboot => 1,
        dry_run      => 1
    }
);
is_deeply( $reboot_dry->{targets},
    ['www:web:web-01'], 'job targets needs_reboot' );
is( run_cmd( $root, 'extend', {} )->{instances}{needs_reboot},
    1, 'extend needs_reboot' );
$schema->resultset('InvAreaSystem')
  ->search( { instance_id     => $web_01_id } )
  ->update( { reboot_required => undef } );

foreach my $listing (
    [ 'inventory.list',  { type => 'system' } ],
    [ 'sneck.list',      {} ],
    [ 'compliance.list', {} ],
  )
{
    my ( $command, $extra ) = @{$listing};
    is_deeply(
        $names->(
            run_cmd(
                $root, $command,
                { %{$extra}, slugs => ['www'], offline => JSON::false() }
            )
        ),
        ['www:web:web-01'],
        $command . ' online'
    );
    is_deeply(
        run_cmd( $root, $command,
            { %{$extra}, slugs => ['www'], offline => JSON::true() } )->{rows},
        [],
        $command . ' offline'
    );
    is_deeply(
        run_cmd(
            $root, $command,
            { %{$extra}, slugs => ['www'], not_seen => 60 }
        )->{rows},
        [],
        $command . ' not_seen'
    );
}
is(
    run_cmd( $root, 'compliance.summary', { offline => JSON::true() } )
      ->{instances},
    0,
    'compliance.summary offline'
);
ok( !eval { run_cmd( $root, 'sneck.list', { not_seen => 0 } ); 1 },
    'sneck.list bad not_seen' );
$schema->resultset('Instance')
  ->search( { name     => 'web-02' } )
  ->update( { lastseen => undef } );
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{status},
    'never',
    'never polled'
);
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list', { slugs => ['www'], not_seen => 86400 }
        )
    ),
    ['www:web:web-02'],
    'never polled matches not_seen'
);

my $offline_dry = run_cmd(
    $root,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'x' },
        slug_targets => ['www'],
        dry_run      => 1
    }
);
is_deeply(
    $offline_dry->{targets},
    [ 'www:web:web-01', 'www:web:web-02' ],
    'dry run targets offline too'
);
is_deeply( $offline_dry->{offline},
    ['www:web:web-02'], 'dry run lists offline' );
$offline_dry = run_cmd(
    $root,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'x' },
        slug_targets => ['www'],
        skip_offline => 1,
        dry_run      => 1
    }
);
is_deeply( $offline_dry->{targets}, ['www:web:web-01'],
    'dry run skip_offline' );
is_deeply( $offline_dry->{offline},
    ['www:web:web-02'], 'dry run lists skipped' );

my $skipping = run_cmd(
    $root,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'x' },
        slug_targets => ['www'],
        skip_offline => 1
    }
);
is_deeply( [ map { $_->{full_name} } @{ $skipping->{tasks} } ],
    ['www:web:web-01'], 'skip_offline leaves out offline' );
is( $skipping->{row}{skip_offline}, 1, 'skip_offline stored' );
my $all_offline = run_cmd(
    $root,
    'job.create',
    {
        job_type         => 'shell',
        job_details      => { run => 'x' },
        instance_targets => ['web-02'],
        skip_offline     => 1
    }
);
is( $all_offline->{row}{state},
    'no_targets', 'only offline targets gives no_targets' );

run_cmd(
    $root,
    'template.create',
    {
        name         => 'skippy',
        job_type     => 'shell',
        job_details  => { run => 'w' },
        skip_offline => 1,
        slug_targets => ['www']
    }
);
my $skippy_job = run_cmd( $root, 'job.create', { template => 'skippy' } );
is( scalar( @{ $skippy_job->{tasks} } ), 1, 'skip_offline from template' );
my $unskippy_job = run_cmd( $root, 'job.create',
    { template => 'skippy', skip_offline => JSON::false() } );
is( scalar( @{ $unskippy_job->{tasks} } ), 2, 'skip_offline overridden' );
run_cmd( $root, 'cron.create',
    { name => 'skippy-cron', schedule => '@daily', template => 'skippy' } );
is(
    run_cmd( $root, 'cron.show', { name => 'skippy-cron' } )
      ->{effective}{skip_offline},
    1,
    'cron skip_offline from template'
);
$schema->resultset('Cron')
  ->search( { name     => 'skippy-cron' } )
  ->update( { next_run => \q{now() - interval '10 seconds'} } );
my ($skippy_fired) =
  grep { $_->{name} eq 'skippy-cron' } @{ $daemon->{cron}->fire_due };
is( $schema->resultset('Job')->find( $skippy_fired->{job_id} )->tasks->count,
    1, 'cron skips offline at each run' );
run_cmd( $root, 'cron.delete',     { name => 'skippy-cron' } );
run_cmd( $root, 'template.delete', { name => 'skippy' } );
run_cmd( $root, 'job.cancel',      { id   => $_ } )
  foreach (
    map { $_->{row}{id} } $skipping,
    $all_offline, $skippy_job, $unskippy_job
  ),
  $skippy_fired->{job_id};
$schema->resultset('Instance')
  ->search( { name     => 'web-02' } )
  ->update( { lastseen => \'now()' } );

# agent versions
my %web01_auth = ( %auth, 'X-DangerNoodle-API-Key' => $new_key );
$t->post_ok( '/api/v1/poll' => \%web01_auth => json => { version => '0.0.1' } )
  ->status_is(200);
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )
      ->{row}{agent_version},
    '0.0.1',
    'agent_version stored'
);
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list',
            { slugs => ['www'], agent_versions => ['0.0.*'] }
        )
    ),
    ['www:web:web-01'],
    'instance.list by agent version'
);
is_deeply(
    $names->( run_cmd( $root, 'sneck.list', { agent_versions => ['0.0.1'] } ) ),
    ['www:web:web-01'],
    'sneck.list by agent version'
);
is_deeply(
    run_cmd( $root, 'compliance.list', { agent_versions => ['9.*'] } )->{rows},
    [],
    'other agent version'
);
$t->post_ok(
    '/api/v1/poll' => \%web01_auth => json => { version => { nope => 1 } } )
  ->status_is(200);
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )
      ->{row}{agent_version},
    '0.0.1',
    'non-string version ignored'
);

# reruns
my $original = run_cmd(
    $root,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'false' },
        slug_targets => ['www'],
        name         => 'flaky'
    }
);
is( scalar( @{ $original->{tasks} } ), 2, 'job to rerun' );
my ($failed_task) =
  grep { $_->{full_name} eq 'www:web:web-02' } @{ $original->{tasks} };
$schema->resultset('Task')
  ->search( { job_id => $original->{row}{id} } )
  ->update( { state  => 'ok' } );
$schema->resultset('Task')
  ->find( $failed_task->{id} )
  ->update( { state => 'failed' } );

my $rerun_dry = run_cmd( $root, 'job.rerun',
    { id => $original->{row}{id}, failed => 1, dry_run => 1 } );
is_deeply( $rerun_dry->{targets}, ['www:web:web-02'],
    'rerun dry run targets the failed' );
is(
    $rerun_dry->{values}{rerun_of},
    $original->{row}{id},
    'rerun dry run values'
);
is(
    $schema->resultset('Job')
      ->search( { rerun_of => $original->{row}{id} } )
      ->count,
    0,
    'dry run created nothing'
);

my $rerun =
  run_cmd( $root, 'job.rerun', { id => $original->{row}{id}, failed => 1 } );
is_deeply( [ map { $_->{full_name} } @{ $rerun->{tasks} } ],
    ['www:web:web-02'], 'rerun of the failed' );
is( $rerun->{row}{rerun_of}, $original->{row}{id}, 'rerun_of' );
is( $rerun->{row}{name},     'flaky',              'rerun keeps the name' );
is( $rerun->{row}{job_details}{run}, 'false',      'rerun keeps the details' );
is( $rerun->{row}{created_by},       'nss:root',   'rerun created_by' );
is(
    scalar(
        @{
            run_cmd( $root, 'job.rerun', { id => $original->{row}{id} } )
              ->{tasks}
        }
    ),
    2,
    'rerun of all'
);
$schema->resultset('Task')
  ->find( $failed_task->{id} )
  ->update( { state => 'ok' } );
ok(
    !eval {
        run_cmd( $root, 'job.rerun',
            { id => $original->{row}{id}, failed => 1 } );
        1;
    },
    'nothing failed to rerun'
);
ok( !eval { run_cmd( $root, 'job.rerun', { id => 'x' } ); 1 },
    'rerun needs a job ID' );
ok( !eval { run_cmd( $ops, 'job.rerun', { id => $original->{row}{id} } ); 1 },
    'rerun needs job.list' );
$schema->resultset('Job')
  ->search( { rerun_of => $original->{row}{id} } )
  ->update( { cancel   => 1 } );
$schema->resultset('Task')->search(
    {
        job_id => {
            -in => $schema->resultset('Job')
              ->search( { rerun_of => $original->{row}{id} } )
              ->get_column('id')
              ->as_query
        }
    }
)->update( { state => 'canceled' } );

# job list filters
my $job_ids = sub {
    return [
        map { $_->{id} } @{
            run_cmd( $root, 'job.list', { limit => 1000, %{ $_[0] } } )->{rows}
        }
    ];
};
my @flaky = @{ $job_ids->( { names => ['flaky'] } ) };
is( scalar(@flaky), 3,                    'job.list by name' );
is( $flaky[-1],     $original->{row}{id}, 'job.list newest first' );
is(
    scalar(
        @{
            $job_ids->(
                { names => ['fla*'], rerun_of => $original->{row}{id} }
            )
        }
    ),
    2,
    'job.list by rerun_of'
);
my $by_cron =
  run_cmd( $root, 'job.list', { created_by => ['cron:*'], limit => 1000 } )
  ->{rows};
ok(
    defined( $by_cron->[0] )
      && !grep( { $_->{created_by} !~ /\Acron:/ } @{$by_cron} ),
    'job.list by created_by'
);
my $failed_jobs =
  run_cmd( $root, 'job.list', { failed => 1, limit => 1000 } )->{rows};
ok( defined( $failed_jobs->[0] ), 'job.list failed finds some' );
ok(
    !grep(
        { !( $_->{failed_tasks} +
                $_->{errored_tasks} +
                $_->{pickup_timedout_tasks} +
                $_->{run_timedout_tasks} +
                $_->{lost_tasks} ) } @{$failed_jobs} ),
    'job.list failed'
);
is_deeply( $job_ids->( { since => '2999-01-01' } ), [], 'job.list since' );
is_deeply( $job_ids->( { until => '2000-01-01' } ), [], 'job.list until' );
is(
    scalar(
        @{
            $job_ids->(
                {
                    names => ['flaky'],
                    since => '2000-01-01',
                    until => '2999-01-01'
                }
            )
        }
    ),
    3,
    'job.list between'
);
my $on_web02 = $job_ids->( { instances => ['web-02'] } );
ok( ( grep { $_ == $original->{row}{id} } @{$on_web02} ),
    'job.list by instance' );
ok(
    !(
        grep { $_ == $rerun->{row}{id} }
        @{ $job_ids->( { instances => ['web-01'], names => ['flaky'] } ) }
    ),
    'job.list by instance leaves out jobs not on it'
);
is_deeply( $job_ids->( { instances => ['nope'] } ),
    [], 'job.list by instance matching nothing' );
my @newest = @{ $job_ids->( {} ) };
is_deeply(
    [
        map { $_->{id} }
          @{ run_cmd( $root, 'job.list', { limit => 2, offset => 1 } )->{rows} }
    ],
    [ @newest[ 1, 2 ] ],
    'job.list limit and offset'
);
run_cmd(
    $root,
    'template.create',
    {
        name             => 'listed',
        job_type         => 'sneck_fetch',
        instance_targets => ['web-01']
    }
);
my $templated = run_cmd( $root, 'job.create', { template => 'listed' } );
is_deeply(
    $job_ids->( { template => 'listed' } ),
    [ $templated->{row}{id} ],
    'job.list by template'
);
run_cmd( $root, 'job.cancel',      { id   => $templated->{row}{id} } );
run_cmd( $root, 'template.delete', { name => 'listed' } );
ok( !eval { run_cmd( $root, 'job.list', { cron => 'nope' } ); 1 },
    'job.list unknown cron' );
ok( !eval { run_cmd( $root, 'job.list', { template => 'nope' } ); 1 },
    'job.list unknown template' );
ok( !eval { run_cmd( $root, 'job.list', { since => 'whenever' } ); 1 },
    'job.list bad time' );
ok( !eval { run_cmd( $root, 'job.list', { offset => -1 } ); 1 },
    'job.list bad offset' );
ok( !eval { run_cmd( $root, 'job.list', { names => ['/(/'] } ); 1 },
    'job.list bad pattern' );

# extend
my $extend = run_cmd( $root, 'extend', {} );
is(
    $extend->{instances}{total},
    $schema->resultset('Instance')->count,
    'extend instance total'
);
is( $extend->{agent_versions}{'0.0.1'}, 1, 'extend agent versions' );
ok( $extend->{tasks}{ok} >= 2,        'extend recent ok tasks' );
ok( exists( $extend->{tasks}{lost} ), 'extend has every task state' );
is( $extend->{hours}, 24, 'extend default hours' );
is(
    $extend->{sneck}{reporting} + $extend->{sneck}{no_results},
    $extend->{instances}{total},
    'extend sneck counts'
);
ok(
    exists( $extend->{crons}{failing} )
      && exists( $extend->{waivers}{expiring} ),
    'extend crons and waivers'
);
ok( !eval { run_cmd( $root, 'extend', { hours => 0 } ); 1 },
    'extend bad hours' );
ok( !eval { run_cmd( $ops, 'extend', {} ); 1 }, 'extend needs its permission' );
run_cmd( $root, 'acl.create',
    { permission => 'extend', nss_groups => ['ops'], instances => ['web-01'] }
);
is( run_cmd( $ops, 'extend', {} )->{instances}{total},
    1, 'extend scoped by the ACL' );

# moving instances
my %web02_auth = (
    'X-DangerNoodle-Name'    => 'www:web:web-02',
    'X-DangerNoodle-API-Key' => 'b' x 40
);
ok(
    !eval {
        run_cmd( $root, 'instance.move',
            { name => 'www:web:web-02', instance => 'web-01' } );
        1;
    },
    'move onto a existing name'
);
ok(
    !eval {
        run_cmd( $root, 'instance.move',
            { name => 'www:web:web-02', group => 'nope' } );
        1;
    },
    'move to a missing group'
);
ok(
    !eval {
        run_cmd( $root, 'instance.move', { name => 'www:web:web-02' } );
        1;
    },
    'move with nothing to change'
);
ok(
    !eval {
        run_cmd( $ops, 'instance.move',
            { name => 'www:web:web-02', group => 'dmz' } );
        1;
    },
    'move needs its permission'
);
my $moved = run_cmd( $root, 'instance.move',
    { name => 'www:web:web-02', group => 'dmz', instance => 'dmz-02' } );
is( $moved->{row}{full_name},     'www:dmz:dmz-02', 'moved' );
is( $moved->{row}{previous_name}, 'www:web:web-02', 'previous_name kept' );
is_deeply( $moved->{row}{group_names},
    [], 'new primary group dropped from secondaries' );

$t->post_ok( '/api/v1/poll' => \%web02_auth => json => {} )
  ->status_is(200)
  ->json_is(
    '/name' => { slug => 'www', group => 'dmz', instance => 'dmz-02' } );
my $regkey2 =
  run_cmd( $root, 'regkey.create', { groups => ['web'], remaining => 1 } );
$t->post_ok( '/api/v1/register' => json =>
      { %register, registration_key => $regkey2->{key}, instance => 'web-02' } )
  ->status_is(409);
ok(
    !eval {
        run_cmd( $root, 'instance.move',
            { name => 'www:web:web-01', instance => 'web-02' } );
        1;
    },
    'can not move onto a pending old name'
);

my %dmz02_auth = ( %web02_auth, 'X-DangerNoodle-Name' => 'www:dmz:dmz-02' );
$t->post_ok( '/api/v1/poll' => \%dmz02_auth => json => {} )
  ->status_is(200)
  ->json_hasnt('/name');
is(
    run_cmd( $root, 'instance.show', { name => 'www:dmz:dmz-02' } )
      ->{row}{previous_name},
    undef,
    'previous_name let go'
);
$t->post_ok( '/api/v1/poll' => \%web02_auth => json => {} )->status_is(401);

$moved = run_cmd( $root, 'instance.move',
    { name => 'www:dmz:dmz-02', group => 'web', instance => 'web-02' } );
is( $moved->{row}{previous_name}, 'www:dmz:dmz-02', 'moved back' );
$moved = run_cmd( $root, 'instance.move',
    { name => 'www:web:web-02', instance => 'web-02b' } );
is( $moved->{row}{previous_name},
    'www:dmz:dmz-02', 'moved again before switching keeps the name it uses' );
$moved = run_cmd( $root, 'instance.move',
    { name => 'www:web:web-02b', group => 'dmz', instance => 'dmz-02' } );
is( $moved->{row}{previous_name}, undef, 'moved back to the name it uses' );
run_cmd( $root, 'instance.move',
    { name => 'www:dmz:dmz-02', group => 'web', instance => 'web-02' } );
$t->post_ok( '/api/v1/poll' => \%web02_auth => json => {} )->status_is(200);
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{previous_name},
    undef,
    'back where it started'
);

# canaries and batches
my @staged_instances;
foreach my $number ( 3 .. 5 ) {
    push(
        @staged_instances,
        $schema->resultset('Instance')->create(
            {
                name    => 'web-0' . $number,
                slug_id =>
                  $schema->resultset('Slug')->find( { name => 'www' } )->id,
                group_id =>
                  $schema->resultset('Group')->find( { name => 'web' } )->id,
                api_key =>
                  Monitoring::Sneck::DangerNoodle::hash_key( 'z' x 40 ),
                lastseen => \'now()',
            }
        )
    );
} ## end foreach my $number ( 3 .. 5 )
my %staged_job = (
    job_type     => 'shell',
    job_details  => { run => 'w' },
    slug_targets => ['www']
);
my $staged_dry = run_cmd( $root, 'job.create',
    { %staged_job, canary => ['www:web:web-01'], batch => '2', dry_run => 1 } );
is_deeply(
    $staged_dry->{stages},
    [
        ['www:web:web-01'],
        [ 'www:web:web-02', 'www:web:web-03' ],
        [ 'www:web:web-04', 'www:web:web-05' ]
    ],
    'dry run stages'
);
is(
    scalar(
        @{
            run_cmd( $root, 'job.create',
                { %staged_job, canary_count => '20%', dry_run => 1 } )
              ->{stages}[0]
        }
    ),
    1,
    'canary_count percent'
);
is(
    scalar(
        @{
            run_cmd(
                $root, 'job.create',
                { %staged_job, batch => '50%', dry_run => 1 }
            )->{stages}
        }
    ),
    2,
    'batch percent'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %staged_job, canary_count => '5', dry_run => 1 } );
        1;
    },
    'canary_count must be under the target count'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %staged_job, canary => ['www:db:*'], dry_run => 1 } );
        1;
    },
    'canary must match a target'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %staged_job, canary => ['*'], canary_count => 1, dry_run => 1 } );
        1;
    },
    'canary and canary_count clash'
);
ok(
    !eval {
        run_cmd( $root, 'job.create', { %staged_job, batch => 'lots' } );
        1;
    },
    'bad batch'
);

my $staged = run_cmd( $root, 'job.create',
    { %staged_job, canary => ['www:web:web-01'], batch => '2' } );
my $staged_id = $staged->{row}{id};
is( $staged->{row}{stages}, 3, 'job stages' );
my %task_of = map { $_->{full_name} => $_ } @{ $staged->{tasks} };
is( $task_of{'www:web:web-03'}{stage},       1,     'task stage' );
is( $task_of{'www:web:web-03'}{released_at}, undef, 'later stages held' );
ok( defined( $task_of{'www:web:web-01'}{released_at} ), 'canary released' );
my $polled_ids = sub {
    $t->post_ok( '/api/v1/poll' => $_[0] => json => {} )->status_is(200);
    return { map { $_->{id} => 1 } @{ $t->tx->res->json->{tasks} } };
};
ok( $polled_ids->( \%web01_auth )->{ $task_of{'www:web:web-01'}{id} },
    'canary handed out' );
ok( !$polled_ids->( \%web02_auth )->{ $task_of{'www:web:web-02'}{id} },
    'held task not handed out' );
$t->post_ok(
    "/api/v1/task/$task_of{'www:web:web-02'}{id}/pickup" => \%web02_auth )
  ->status_is(409);

$schema->resultset('Task')
  ->find( $task_of{'www:web:web-03'}{id} )
  ->update( { ctime => \q{now() - interval '9 days'} } );
my $staged_swept = $jobs->sweep;
ok( !$staged_swept->{released}, 'nothing released while canaries run' );
is( $schema->resultset('Task')->find( $task_of{'www:web:web-03'}{id} )->state,
    'pending', 'held tasks do not time out' );

$schema->resultset('Task')
  ->find( $task_of{'www:web:web-01'}{id} )
  ->update( { state => 'ok' } );
ok( $jobs->sweep->{released} >= 1, 'canaries ok, next stage released' );
is( $schema->resultset('Job')->find($staged_id)->stage, 1, 'job on stage 1' );
ok( $polled_ids->( \%web02_auth )->{ $task_of{'www:web:web-02'}{id} },
    'released task handed out' );

$schema->resultset('Task')
  ->find( $task_of{'www:web:web-02'}{id} )
  ->update( { state => 'failed' } );
$schema->resultset('Task')
  ->find( $task_of{'www:web:web-03'}{id} )
  ->update( { state => 'ok' } );
ok( $jobs->sweep->{halted} >= 1, 'batch failure halts' );
my $halted = $schema->resultset('Job')->find($staged_id);
ok( $halted->halted, 'job halted' );
is( $halted->state, 'done', 'halted job done' );
is( $schema->resultset('Task')->find( $task_of{'www:web:web-04'}{id} )->state,
    'canceled', 'held tasks canceled' );

ok( !eval { run_cmd( $ops, 'job.release', { id => $staged_id } ); 1 },
    'release needs job.create' );
is( run_cmd( $root, 'job.release', { id => $staged_id } )->{released},
    2, 'released by hand' );
$halted->discard_changes;
ok( !$halted->halted, 'no longer halted' );
is( $halted->stage, 2, 'on the last stage' );
my $task04 = $schema->resultset('Task')->find( $task_of{'www:web:web-04'}{id} );
is( $task04->state, 'pending', 'held tasks back' );
ok( defined( $task04->released_at ), 'and released' );
ok( !eval { run_cmd( $root, 'job.release', { id => $staged_id } ); 1 },
    'nothing left to release' );
run_cmd( $root, 'job.cancel', { id => $staged_id } );

my $tolerant = run_cmd( $root, 'job.create',
    { %staged_job, batch => '2', max_failures => '50%' } );
my @first_stage = grep { $_->{stage} == 0 } @{ $tolerant->{tasks} };
$schema->resultset('Task')
  ->find( $first_stage[0]{id} )
  ->update( { state => 'failed' } );
$schema->resultset('Task')
  ->find( $first_stage[1]{id} )
  ->update( { state => 'ok' } );
$jobs->sweep;
is( $schema->resultset('Job')->find( $tolerant->{row}{id} )->stage,
    1, 'failures within max_failures' );
run_cmd( $root, 'job.cancel', { id => $tolerant->{row}{id} } );

my $strict = run_cmd( $root, 'job.create',
    { %staged_job, canary_count => 1, max_failures => '5' } );
my ($canary_task) = grep { $_->{stage} == 0 } @{ $strict->{tasks} };
$schema->resultset('Task')
  ->find( $canary_task->{id} )
  ->update( { state => 'errored' } );
$jobs->sweep;
ok( $schema->resultset('Job')->find( $strict->{row}{id} )->halted,
    'any canary failure halts' );

run_cmd( $root, 'template.create',
    { name => 'rolling', %staged_job, batch => '2' } );
my $rolling = run_cmd( $root, 'job.create', { template => 'rolling' } );
is( $rolling->{row}{stages}, 3, 'batch from template' );
is(
    run_cmd(
        $root, 'job.create',
        { template => 'rolling', batch => '5', dry_run => 1 }
    )->{stages}[0][4],
    'www:web:web-05',
    'batch overridden'
);
run_cmd(
    $root,
    'cron.create',
    {
        name         => 'rolling-cron',
        schedule     => '@daily',
        template     => 'rolling',
        canary_count => '1'
    }
);
my $rolling_cron =
  run_cmd( $root, 'cron.show', { name => 'rolling-cron' } )->{effective};
is( $rolling_cron->{batch},        '2', 'cron batch from template' );
is( $rolling_cron->{canary_count}, '1', 'cron canary_count' );
ok(
    !eval {
        run_cmd( $root, 'cron.edit', { name => 'rolling-cron', batch => '0' } );
        1;
    },
    'cron bad batch'
);
run_cmd( $root, 'cron.delete', { name => 'rolling-cron' } );

my $staged_rerun =
  run_cmd( $root, 'job.rerun', { id => $rolling->{row}{id}, batch => '1' } );
is( $staged_rerun->{row}{stages}, 5, 'rerun with its own batch' );
is(
    run_cmd( $root, 'job.rerun', { id => $rolling->{row}{id}, dry_run => 1 } )
      ->{values}{batch},
    undef,
    'rerun does not copy staging'
);

ok( run_cmd( $root, 'extend', {} )->{jobs}{halted} >= 1, 'extend halted jobs' );

run_cmd( $root, 'job.cancel', { id => $_ } )
  foreach ( $rolling->{row}{id}, $staged_rerun->{row}{id} );
run_cmd( $root, 'template.delete', { name => 'rolling' } );
$_->delete foreach (@staged_instances);

# pausing, many at once, job results, and sneckaries
my %extra_auth;
my @extra_instances;
foreach my $number ( 3 .. 5 ) {
    my $name = 'web-0' . $number;
    push(
        @extra_instances,
        $schema->resultset('Instance')->create(
            {
                name    => $name,
                slug_id =>
                  $schema->resultset('Slug')->find( { name => 'www' } )->id,
                group_id =>
                  $schema->resultset('Group')->find( { name => 'web' } )->id,
                api_key =>
                  Monitoring::Sneck::DangerNoodle::hash_key( 'z' x 40 ),
                lastseen => \'now()',
            }
        )
    );
    $extra_auth{$name} = {
        'X-DangerNoodle-Name'    => 'www:web:' . $name,
        'X-DangerNoodle-API-Key' => 'z' x 40
    };
} ## end foreach my $number ( 3 .. 5 )
my %www_job = (
    job_type     => 'shell',
    job_details  => { run => 'w' },
    slug_targets => ['www']
);

my $paused = run_cmd( $root, 'instance.pause',
    { name => 'www:web:web-03', reason => 'disk swap' } );
is_deeply( $paused->{instances}, ['www:web:web-03'], 'paused one' );
my $web03 =
  run_cmd( $root, 'instance.show', { name => 'www:web:web-03' } )->{row};
is( $web03->{paused},       1,           'instance paused' );
is( $web03->{pause_reason}, 'disk swap', 'pause reason' );
is_deeply(
    $names->(
        run_cmd(
            $root, 'instance.list',
            { slugs => ['www'], paused => JSON::true() }
        )
    ),
    ['www:web:web-03'],
    'instance.list paused'
);
ok(
    !grep( { $_ eq 'www:web:web-03' } @{
            $names->(
                run_cmd( $root, 'instance.list', { paused => JSON::false() } )
            )
    } ),
    'instance.list not paused'
);

my $paused_dry = run_cmd( $root, 'job.create', { %www_job, dry_run => 1 } );
is_deeply( $paused_dry->{paused}, ['www:web:web-03'], 'dry run lists paused' );
ok( !grep( { $_ eq 'www:web:web-03' } @{ $paused_dry->{targets} } ),
    'paused left out of jobs' );
my $with_paused =
  run_cmd( $root, 'job.create', { %www_job, include_paused => 1 } );
my ($paused_task) =
  grep { $_->{full_name} eq 'www:web:web-03' } @{ $with_paused->{tasks} };
ok( defined($paused_task), 'include_paused gives paused instances tasks' );
$t->post_ok( '/api/v1/poll' => $extra_auth{'web-03'} => json => {} )
  ->status_is(200)
  ->json_is( '/tasks' => [] );
$t->post_ok( "/api/v1/task/$paused_task->{id}/pickup" => $extra_auth{'web-03'} )
  ->status_is(409);
run_cmd( $root, 'instance.resume', { name => 'www:web:web-03' } );
$t->post_ok( '/api/v1/poll' => $extra_auth{'web-03'} => json => {} )
  ->status_is(200)
  ->json_is( '/tasks/0/id' => $paused_task->{id} );
run_cmd( $root, 'job.cancel', { id => $with_paused->{row}{id} } );

run_cmd( $root, 'instance.pause',
    { name => 'www:web:web-04', until => '2999-01-01' } );
$schema->resultset('Instance')
  ->find( $extra_instances[1]->id )
  ->update( { paused_until => \q{now() - interval '1 minute'} } );
ok( $jobs->sweep->{unpaused} >= 1, 'pause runs out' );
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-04' } )
      ->{row}{paused},
    0,
    'resumed by the sweeper'
);
ok(
    !eval {
        run_cmd( $root, 'instance.pause',
            { name => 'www:web:web-04', until => '2000-01-01' } );
        1;
    },
    'pause until must be in the future'
);
ok(
    !eval {
        run_cmd( $ops, 'instance.pause', { name => 'www:web:web-04' } );
        1;
    },
    'pause needs its permission'
);

my $bulk_dry = run_cmd( $root, 'instance.pause',
    { instances => [ 'web-03', 'web-04' ], dry_run => 1 } );
is_deeply(
    $bulk_dry->{instances},
    [ 'www:web:web-03', 'www:web:web-04' ],
    'bulk dry run lists them'
);
is( run_cmd( $root, 'instance.list', { paused => JSON::true() } )->{rows}[0],
    undef, 'bulk dry run changes nothing' );
run_cmd( $root, 'instance.pause',
    { instances => [ 'web-03', 'web-04' ], reason => 'bulk' } );
is_deeply(
    $names->( run_cmd( $root, 'instance.list', { paused => JSON::true() } ) ),
    [ 'www:web:web-03', 'www:web:web-04' ],
    'bulk pause'
);
is( run_cmd( $root, 'extend', {} )->{instances}{paused}, 2, 'extend paused' );
run_cmd( $root, 'instance.resume', { paused => JSON::true() } );
is( run_cmd( $root, 'instance.list', { paused => JSON::true() } )->{rows}[0],
    undef, 'bulk resume by the paused filter' );
ok( !eval { run_cmd( $root, 'instance.delete', {} ); 1 },
    'bulk needs a filter' );
ok(
    !eval { run_cmd( $root, 'instance.delete', { instances => ['nope'] } ); 1 },
    'bulk matching nothing'
);
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'instance.pause',
        nss_groups => ['ops'],
        instances  => ['web-03']
    }
);
ok(
    !eval {
        run_cmd( $ops, 'instance.pause',
            { instances => [ 'web-03', 'web-04' ] } );
        1;
    },
    'bulk refused if any is not allowed'
);
is( run_cmd( $root, 'instance.list', { paused => JSON::true() } )->{rows}[0],
    undef, 'and nothing changed' );
is_deeply(
    run_cmd( $ops, 'instance.pause', { instances => ['web-03'] } )->{instances},
    ['www:web:web-03'],
    'allowed bulk'
);
run_cmd( $root, 'instance.resume', { name => 'www:web:web-03' } );

my $bulk_edit = run_cmd( $root, 'instance.edit',
    { instances => [ 'web-03', 'web-04' ], add_groups => ['dmz'] } );
is_deeply(
    $bulk_edit->{instances},
    [ 'www:web:web-03', 'www:web:web-04' ],
    'bulk edit'
);
is_deeply(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-04' } )
      ->{row}{group_names},
    ['dmz'],
    'group added'
);
run_cmd( $root, 'instance.edit',
    { name => 'www:web:web-04', remove_groups => ['dmz'] } );
is_deeply(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-04' } )
      ->{row}{group_names},
    [],
    'group removed'
);
run_cmd( $root, 'instance.edit', { instances => ['web-03'], groups => [] } );

# job results
my $grouped = run_cmd(
    $root,
    'job.create',
    {
        %www_job,
        slug_targets     => [],
        instance_targets => [ 'web-03', 'web-04', 'web-05' ]
    }
);
my %grouped_task = map { $_->{full_name} => $_ } @{ $grouped->{tasks} };
foreach my $pair (
    [ 'www:web:web-03', "fine\n",              'ok',     0 ],
    [ 'www:web:web-04', "fine\n",              'ok',     0 ],
    [ 'www:web:web-05', "disk full\nreally\n", 'failed', 1 ]
  )
{
    my ( $full_name, $output, $state, $exit ) = @{$pair};
    my $task_dir =
      $dn->results_dir( $grouped->{row}{id}, $grouped_task{$full_name}{id} );
    File::Path::make_path($task_dir);
    open( my $out, '>', "$task_dir/combined" ) or die $OS_ERROR;
    print $out $output;
    close($out);
    $schema->resultset('Task')
      ->find( $grouped_task{$full_name}{id} )
      ->update( { state => $state, exit => $exit } );
} ## end foreach my $pair ( [ 'www:web:web-03', "fine\n"...])
my $results = run_cmd( $root, 'job.results', { id => $grouped->{row}{id} } );
is( scalar( @{ $results->{groups} } ), 2, 'job.results groups' );
is( $results->{groups}[0]{count},      2, 'biggest group first' );
is_deeply(
    $results->{groups}[0]{instances},
    [ 'www:web:web-03', 'www:web:web-04' ],
    'group instances'
);
is_deeply(
    $results->{groups}[0]{task_ids},
    [ $grouped_task{'www:web:web-03'}{id}, $grouped_task{'www:web:web-04'}{id} ],
    'group task ids'
);
is( $results->{groups}[0]{output}, "fine\n", 'group output' );
is( $results->{groups}[1]{exit},   1,        'group exit' );
is(
    run_cmd( $root, 'job.results', { id => $grouped->{row}{id}, lines => 1 } )
      ->{groups}[1]{output},
    "disk full\n",
    'job.results lines'
);
is(
    run_cmd( $root, 'job.results',
        { id => $grouped->{row}{id}, lines => 1, tail => 1 } )->{groups}[1]{output},
    "really\n",
    'job.results tail'
);
is(
    scalar(
        @{
            run_cmd( $root, 'job.results',
                { id => $grouped->{row}{id}, which => 'stdout' } )->{groups}
        }
    ),
    2,
    'job.results by stdout, which is missing'
);
ok(
    !eval {
        run_cmd( $root, 'job.results',
            { id => $grouped->{row}{id}, which => 'nope' } );
        1;
    },
    'job.results bad which'
);
ok(
    !eval { run_cmd( $ops, 'job.results', { id => $grouped->{row}{id} } ); 1 },
    'job.results needs job.list'
);

# sneckaries
ok(
    !eval {
        run_cmd( $root, 'job.create', { %www_job, sneckary => ['http'] } );
        1;
    },
    'sneckary needs canaries'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %www_job, canary_count => 1, sneckary => ['/(/'] } );
        1;
    },
    'bad sneckary pattern'
);
my $sneckary = run_cmd(
    $root,
    'job.create',
    {
        %www_job,
        canary           => ['www:web:web-03'],
        sneckary         => [ 'http', 'compliance:CIS-*' ],
        sneckary_timeout => 60
    }
);
my %sneckary_task = map { $_->{full_name} => $_ } @{ $sneckary->{tasks} };
my $canary_id     = $sneckary_task{'www:web:web-03'}{id};
$t->post_ok( "/api/v1/task/$canary_id/pickup" => $extra_auth{'web-03'} )
  ->status_is(200)
  ->json_is( '/sneckary'         => [ 'http', 'compliance:CIS-*' ] )
  ->json_is( '/sneckary_timeout' => 60 );
$t->post_ok(
    "/api/v1/task/$canary_id/finish" => $extra_auth{'web-03'} => form => {
        state           => 'ok',
        exit            => 0,
        sneckary        => 'failed',
        sneckary_detail => 'check http exited 2'
    }
)->status_is(200);
my $sneckary_row = $schema->resultset('Task')->find($canary_id);
is( $sneckary_row->sneckary, 'failed', 'sneckary stored' );
is(
    $sneckary_row->sneckary_detail,
    'check http exited 2',
    'sneckary detail stored'
);
$jobs->sweep;
ok( $schema->resultset('Job')->find( $sneckary->{row}{id} )->halted,
    'failed sneckary halts even if the task was ok' );
is(
    run_cmd( $root, 'job.results', { id => $sneckary->{row}{id} } )
      ->{groups}[-1]{sneckary},
    'failed',
    'job.results sneckary'
);

my $sneckary_ok = run_cmd( $root, 'job.create',
    { %www_job, canary => ['www:web:web-04'], sneckary => ['http'] } );
my ($ok_canary) =
  grep { $_->{full_name} eq 'www:web:web-04' } @{ $sneckary_ok->{tasks} };
$t->post_ok( "/api/v1/task/$ok_canary->{id}/pickup" => $extra_auth{'web-04'} )
  ->status_is(200)
  ->json_is( '/sneckary_timeout' => 420 );
$t->post_ok(
    "/api/v1/task/$ok_canary->{id}/finish" => $extra_auth{'web-04'} => form =>
      { state => 'ok', exit => 0, sneckary => 'passed' } )->status_is(200);
$jobs->sweep;
is( $schema->resultset('Job')->find( $sneckary_ok->{row}{id} )->stage,
    1, 'passed sneckary moves on' );

my $old_agent = run_cmd( $root, 'job.create',
    { %www_job, canary => ['www:web:web-05'], sneckary => ['http'] } );
my ($old_canary) =
  grep { $_->{full_name} eq 'www:web:web-05' } @{ $old_agent->{tasks} };
$t->post_ok( "/api/v1/task/$old_canary->{id}/pickup" => $extra_auth{'web-05'} )
  ->status_is(200);
$t->post_ok(
    "/api/v1/task/$old_canary->{id}/finish" => $extra_auth{'web-05'} => form =>
      { state => 'ok', exit => 0 } )->status_is(200);
is( $schema->resultset('Task')->find( $old_canary->{id} )->sneckary,
    'failed', 'no sneckary from the agent is a failure' );
my ($later_task) = grep { $_->{stage} == 1 } @{ $old_agent->{tasks} };
$t->post_ok( "/api/v1/task/$later_task->{id}/pickup" => $extra_auth{'web-03'} )
  ->status_is(409);

run_cmd( $root, 'template.create',
    { name => 'proving', %www_job, canary_count => '1', sneckary => ['http'] }
);
is_deeply(
    run_cmd( $root, 'job.create', { template => 'proving', dry_run => 1 } )
      ->{values}{sneckary},
    ['http'],
    'sneckary from template'
);
run_cmd( $root, 'template.delete', { name => 'proving' } );

run_cmd( $root, 'job.cancel', { id => $_ } )
  foreach ( map { $_->{row}{id} } $grouped,
    $sneckary, $sneckary_ok, $old_agent );
$_->delete foreach (@extra_instances);

# secrets
my $b64 = sub { return MIME::Base64::encode_base64( $_[0], '' ) };
ok( !eval { run_cmd( $root, 'secret.create', { name => 'db_password' } ); 1 },
    'secret needs a value' );
my $secret = run_cmd(
    $root,
    'secret.create',
    {
        name         => 'db_password',
        value_base64 => $b64->('hunter2'),
        instances    => ['web-01'],
        description  => 'backups'
    }
);
is( $secret->{row}{has_value}, 1, 'secret created' );
ok( !exists( $secret->{row}{value} ), 'value not returned' );
ok( -f "$dir/secrets.key",            'key file created' );
is( ( stat("$dir/secrets.key") )[2] & 07777, 0640, 'key file mode' );
my ($stored_value) =
  $schema->storage->dbh->selectrow_array('SELECT value FROM secret_values');
unlike( $stored_value, qr/hunter2/, 'value encrypted at rest' );
ok(
    !eval {
        run_cmd( $root, 'secret.create',
            { name => 'db_password', value_base64 => $b64->('x') } );
        1;
    },
    'secret names are unique'
);
ok( !eval { run_cmd( $ops, 'secret.list', {} ); 1 },
    'secret.list needs its permission' );
{
    # secret permissions have no scope, so a scoped entry grants nothing
    my $scoped = run_cmd( $root, 'acl.create',
        { permission => 'secret.list', nss_groups => ['ops'], slugs => ['www'] } );
    ok( !eval { run_cmd( $ops, 'secret.list', {} ); 1 },
        'a scoped secret.list entry does not grant it' );
    ok( !eval { run_cmd( $ops, 'secret.show', { name => 'db_password' } ); 1 },
        'nor secret.show' );
    run_cmd( $root, 'acl.delete', { id => $scoped->{row}{id} } );
}
is( run_cmd( $root, 'secret.list', {} )->{rows}[0]{name},
    'db_password', 'secret.list' );

my %secret_job = (
    job_type    => 'shell',
    job_details =>
      { run => 'mysqldump', secret_env => { MYSQL_PWD => 'db_password' } }
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %secret_job, slug_targets => ['www'] } );
        1;
    },
    'secret limited to its instances'
);
like(
    $EVAL_ERROR,
    qr/may not be used on: www:web:web-02/,
    'scope error names the instance'
);
ok(
    !eval {
        run_cmd(
            $root,
            'job.create',
            {
                %secret_job,
                job_details => { run => 'x', secret_env => { A => 'nope' } },
                instance_targets => ['web-01']
            }
        );
        1;
    },
    'unknown secret'
);
ok(
    !eval {
        run_cmd(
            $root,
            'job.create',
            {
                %secret_job,
                job_details => {
                    run        => 'x',
                    env        => { A => 1 },
                    secret_env => { A => 'db_password' }
                },
                instance_targets => ['web-01']
            }
        );
        1;
    },
    'env and secret_env clash'
);
ok(
    !eval {
        run_cmd( $ops, 'job.create',
            { %secret_job, instance_targets => ['web-01'] } );
        1;
    },
    'secret jobs need secret.use'
);
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'secret.use',
        nss_groups => ['ops'],
        instances  => ['web-01']
    }
);
my $secret_task_job = run_cmd( $ops, 'job.create',
    { %secret_job, instance_targets => ['web-01'] } );
is_deeply(
    $secret_task_job->{row}{job_details}{secret_env},
    { MYSQL_PWD => 'db_password' },
    'only the name stored'
);
my ($history_hits) = $schema->storage->dbh->selectrow_array(
    q{SELECT count(*) FROM jobs_history WHERE new::text LIKE '%hunter2%'});
is( $history_hits, 0, 'value not in job history' );
$t->post_ok(
    "/api/v1/task/$secret_task_job->{tasks}[0]{id}/pickup" => \%web01_auth )
  ->status_is(200)
  ->json_is( '/job_details/env/MYSQL_PWD' => 'hunter2' )
  ->json_hasnt('/job_details/secret_env');

run_cmd( $root, 'secret.create',
    { name => 'deploy_key', value_base64 => $b64->("\x00\x01key\n") } );
my $file_job = run_cmd(
    $root,
    'job.create',
    {
        job_type    => 'script',
        job_details =>
          { script => 'ls', secret_files => { id_deploy => 'deploy_key' } },
        instance_targets => ['web-01']
    }
);
$t->post_ok( "/api/v1/task/$file_job->{tasks}[0]{id}/pickup" => \%web01_auth )
  ->status_is(200)
  ->json_is( '/job_details/files/id_deploy' => $b64->("\x00\x01key\n") );

run_cmd( $root, 'secret.edit',
    { name => 'db_password', value_base64 => $b64->('correct horse') } );
my $secret_history =
  run_cmd( $root, 'secret.history', { name => 'db_password' } );
ok( scalar( @{ $secret_history->{rows} } ) >= 2, 'secret history' );
ok(
    !grep( { JSON->new->canonical(1)->encode($_) =~ /hunter2|correct horse/ }
        @{ $secret_history->{rows} } ),
    'no values in secret history'
);
my $later = run_cmd( $root, 'job.create',
    { %secret_job, instance_targets => ['web-01'] } );
run_cmd( $root, 'secret.delete', { name => 'db_password' } );
$t->post_ok( "/api/v1/task/$later->{tasks}[0]{id}/pickup" => \%web01_auth )
  ->status_is(500);
is( $schema->resultset('Task')->find( $later->{tasks}[0]{id} )->state,
    'pending', 'task left pending without its secret' );

run_cmd(
    $root,
    'template.create',
    {
        name        => 'with-key',
        job_type    => 'script',
        job_details => { script => 'ls', secret_files => { a => 'deploy_key' } }
    }
);
is_deeply(
    run_cmd(
        $root,
        'job.create',
        {
            template         => 'with-key',
            job_details      => { secret_files => { b => 'deploy_key' } },
            instance_targets => ['web-01'],
            dry_run          => 1
        }
    )->{values}{job_details}{secret_files},
    { a => 'deploy_key', b => 'deploy_key' },
    'secret_files merged with the template'
);
run_cmd( $root, 'template.delete', { name => 'with-key' } );
run_cmd( $root, 'job.cancel',      { id   => $_ } )
  foreach ( map { $_->{row}{id} } $secret_task_job, $file_job, $later );
run_cmd( $root, 'secret.delete', { name => 'deploy_key' } );

# health in the extend
$daemon->{health}{started} = time - 100;
$daemon->_ran( 'sweep', 1 );
$daemon->_ran( 'cron',  0 );
my $health = run_cmd( $root, 'extend', {} )->{health};
ok( $health->{uptime} >= 100, 'health uptime' );
is( $health->{sweep_ok},  1,     'health sweep ok' );
is( $health->{cron_ok},   0,     'health cron failed' );
is( $health->{prune_ago}, undef, 'health prune not run yet' );
ok( $health->{db_bytes} > 0,             'health db size' );
ok( defined( $health->{last_poll_ago} ), 'health last poll' );
ok( exists( $health->{crons_overdue} ) && exists( $health->{results_bytes} ),
    'health crons and results' );

# export and import
ok( !eval { run_cmd( $ops, 'config.export', {} ); 1 }, 'export needs a admin' );
my $exported = run_cmd( $root, 'config.export', {} );
is( $exported->{version}, 1, 'export version' );
ok( grep( { $_->{name} eq 'www' } @{ $exported->{slugs} } ),
    'export has slugs' );
ok( defined( $exported->{acl}[0] ), 'export has ACL entries' );
my $same =
  run_cmd( $root, 'config.import', { data => $exported, dry_run => 1 } );
is_deeply(
    [
        map {
            @{ $same->{$_}{create} }, @{ $same->{$_}{update} },
              @{ $same->{$_}{delete} }
        } @Monitoring::Sneck::DangerNoodle::Export::TYPES
    ],
    [],
    'importing a export changes nothing'
) or diag( explain($same) );
{
    # a template's min_interval and sign_until go with it
    run_cmd( $root, 'template.create',
        { name => 'exp-tpl', job_type => 'shell', job_details => { run => 'true' }, min_interval => 300, sign_until => '2099-01-01' } );
    my $templates_exported = run_cmd( $root, 'config.export', { types => ['templates'] } );
    my ($exp_tpl) = grep { $_->{name} eq 'exp-tpl' } @{ $templates_exported->{templates} };
    is_deeply( [ @{$exp_tpl}{qw(min_interval sign_until)} ], [ 300, '2099-01-01 00:00:00+00' ],
        'template min_interval and sign_until exported' );
    my $tpl_same = run_cmd( $root, 'config.import', { data => $templates_exported, dry_run => 1 } );
    is( $tpl_same->{templates}{unchanged}, scalar( @{ $templates_exported->{templates} } ), 'and import unchanged' );
    run_cmd( $root, 'template.delete', { name => 'exp-tpl' } );
    $exp_tpl->{min_interval} = 600;
    run_cmd( $root, 'config.import', { data => { version => 1, templates => [$exp_tpl] } } );
    is( $schema->resultset('Template')->find( { name => 'exp-tpl' } )->min_interval, 600, 'brought back with it' );
    run_cmd( $root, 'template.delete', { name => 'exp-tpl' } );
}

run_cmd( $root, 'secret.create',
    { name => 'exported', value_base64 => $b64->('s3cret'), groups => ['web'] }
);
my $with_secret = run_cmd( $root, 'config.export', { types => ['secrets'] } );
is_deeply(
    [ keys( %{ $with_secret->{secrets}[0] } ) ],
    [ grep { $_ ne 'value' } keys( %{ $with_secret->{secrets}[0] } ) ],
    'secret values not exported'
);
ok( !exists( $with_secret->{slugs} ), 'export limited to types' );
run_cmd( $root, 'secret.delete', { name => 'exported' } );
is_deeply(
    run_cmd( $root, 'config.import', { data => $with_secret } )
      ->{secrets}{skip},
    ['exported, which needs a value'],
    'missing secrets skipped'
);

my %import_changes = %{ JSON->new->decode( JSON->new->encode($exported) ) };
push(
    @{ $import_changes{slugs} },
    { name => 'imported', description => 'from a file' }
);
push(
    @{ $import_changes{acl} },
    {
        permission  => 'job.list',
        description => 'imported',
        nss_users   => [],
        nss_groups  => ['auditors'],
        slugs       => [],
        groups      => [],
        instances   => []
    }
);
push(
    @{ $import_changes{templates} },
    {
        name             => 'imported-uptime',
        job_type         => 'shell',
        job_details      => { run => 'uptime' },
        instance_targets => ['web-01']
    }
);
my $import_dry =
  run_cmd( $root, 'config.import', { data => \%import_changes, dry_run => 1 } );
is_deeply( $import_dry->{slugs}{create}, ['imported'], 'import dry run slug' );
is_deeply( $import_dry->{templates}{create},
    ['imported-uptime'], 'import dry run template' );
is_deeply(
    $import_dry->{acl}{create},
    ['job.list for groups auditors'],
    'import dry run ACL entry'
);
ok( !$schema->resultset('Slug')->find( { name => 'imported' } ),
    'dry run changed nothing' );
run_cmd( $root, 'config.import', { data => \%import_changes } );
ok( $schema->resultset('Slug')->find( { name => 'imported' } ),
    'import created the slug' );
ok( $schema->resultset('Template')->find( { name => 'imported-uptime' } ),
    'import created the template' );
is_deeply(
    run_cmd( $root, 'config.import',
        { data => \%import_changes, dry_run => 1 } )->{acl}{create},
    [],
    'import is idempotent'
);

$import_changes{templates}[-1]{run_timeout} = 30;
is_deeply(
    run_cmd(
        $root, 'config.import',
        { data => \%import_changes, types => ['templates'] }
    )->{templates}{update},
    ['imported-uptime'],
    'import updates'
);
is(
    $schema->resultset('Template')
      ->find( { name => 'imported-uptime' } )
      ->run_timeout,
    30,
    'template updated'
);

my %broken = %import_changes;
$broken{slugs} =
  [ @{ $import_changes{slugs} }, { name => 'never-made', description => 'x' } ];
$broken{templates} =
  [ { name => 'broken', job_type => 'shell', job_details => {} } ];
ok( !eval { run_cmd( $root, 'config.import', { data => \%broken } ); 1 },
    'bad import fails' );
like( $EVAL_ERROR, qr/templates "broken"/, 'bad import names the entry' );
ok( !$schema->resultset('Slug')->find( { name => 'never-made' } ),
    'bad import changed nothing' );

my $replace = run_cmd( $root, 'config.import',
    { data => $exported, types => [ 'acl', 'templates' ], replace => 1 } );
is_deeply(
    $replace->{acl}{delete},
    ['job.list for groups auditors'],
    'replace deletes ACL entries not in the file'
);
is_deeply( $replace->{templates}{delete},
    ['imported-uptime'], 'replace deletes templates not in the file' );
ok( $schema->resultset('Slug')->find( { name => 'imported' } ),
    'replace leaves types not imported alone' );
$schema->resultset('Slug')->find( { name => 'imported' } )->delete;
ok(
    !eval {
        run_cmd( $root, 'config.import', { data => { version => 2 } } );
        1;
    },
    'unknown export version'
);

# CMDB
ok( !eval { run_cmd( $root, 'cmdb.sync', {} ); 1 }, 'sync needs cmdb_dir' );

# the default layout, matched by path
{
    my $default_dir = "$dir/cmdb_default";
    foreach my $sub_dir ( '', '/www', map { "/www/$_" } qw(json_confs yaml_confs toml_confs shell_confs) ) {
        mkdir( $default_dir . $sub_dir ) if !-d $default_dir . $sub_dir;
    }
    my %files = (
        'www/json_confs/web-01.json' => '{"DN_FULL_NAME":"www:web:web-01","ROLE":"web","SYSTEM_NAME":"web-01"}',
        'www/yaml_confs/web-01.yaml' => "ROLE: web\nSYSTEM_NAME: web-01\n",
        'www/toml_confs/web-01.toml' => "ROLE = \"web\"\nSYSTEM_NAME = \"web-01\"\n",
        'www/shell_confs/web-01.sh'  => "ROLE=web\nSYSTEM_NAME=web-01\n",
    );
    foreach my $path ( keys(%files) ) {
        open( my $out, '>', "$default_dir/$path" ) or die $OS_ERROR;
        print $out $files{$path};
        close($out);
    }
    $dn->config->{cmdb_dir} = $default_dir;
    delete( $dn->config->{cmdb_path} );

    my $default_sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $default_sync->{added}, ['www:web:web-01'], 'default layout added the system by its full name' );
    is_deeply( $default_sync->{matched}, ['www:web:web-01'], 'default layout matches by full name' );
    my $by_name = $schema->resultset('CmdbSystem')->find( { full_name => 'www:web:web-01' } );
    is(
        $schema->resultset('Instance')->find( $by_name->instance_id )->name,
        'web-01', 'bound to the instance of that full name'
    );

    unlink( map { "$default_dir/$_" } keys(%files) );
    ok( !eval { run_cmd( $root, 'cmdb.sync', {} ); 1 }, 'nothing matching the path refuses to sync' );
    open( my $ghost_fh, '>', "$default_dir/www/json_confs/web-02.json" ) or die $OS_ERROR;
    print $ghost_fh '{"SYSTEM_NAME":"web-02","SLUG":"www","GROUP":"web","INSTANCE":"web-02"}';
    close($ghost_fh);
    is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{removed}, ['www:web:web-01'], 'gone from the CMDB, removed' );
    unlink("$default_dir/www/json_confs/web-02.json");
    $schema->resultset('CmdbSystem')->delete;
}
my $cmdb_dir     = "$dir/cmdb";
my $write_system = sub {
    my ( $name, $vars ) = @_;
    # Named after the instance of that name in www:web, unless set.
    $vars = { DN_FULL_NAME => "www:web:$name", %{$vars} };
    foreach
      my $sub_dir ( '', qw(/json_confs /yaml_confs /toml_confs /shell_confs) )
    {
        mkdir( $cmdb_dir . $sub_dir ) if !-d $cmdb_dir . $sub_dir;
    }
    my @plain = grep { !ref( $vars->{$_} ) } sort( keys( %{$vars} ) );
    my %files = (
        "json_confs/$name.json" => JSON->new->canonical(1)->encode($vars),
        "yaml_confs/$name.yaml" =>
          join( '', map { "$_: $vars->{$_}\n" } @plain ),
        "toml_confs/$name.toml" =>
          join( '', map { "$_ = \"$vars->{$_}\"\n" } @plain ),
        "shell_confs/$name.sh" => join( '', map { "$_=$vars->{$_}\n" } @plain ),
    );
    foreach my $path ( keys(%files) ) {
        open( my $out, '>:encoding(UTF-8)', "$cmdb_dir/$path" ) or die $OS_ERROR;
        print $out $files{$path};
        close($out);
    }
}; ## end $write_system = sub
my $drop_system = sub {
    unlink(
        map { "$cmdb_dir/$_" } (
            "json_confs/$_[0].json", "yaml_confs/$_[0].yaml",
            "toml_confs/$_[0].toml", "shell_confs/$_[0].sh"
        )
    );
};
$write_system->(
    'web-01',
    {
        SYSTEM_NAME => 'web-01',
        snmpd       => { enable => 'yes' },
        ROLE        => 'web',
        SITE        => 'dc2',
        PORTS       => [ 80, 443 ],
        ENABLED     => JSON::true()
    }
);
$write_system->(
    'second',
    {
        SYSTEM_NAME  => 'second',
        ROLE         => 'web',
        DN_FULL_NAME => 'www:web:web-02'
    }
);
$write_system->( 'default', { SYSTEM_NAME => 'default', ROLE => 'unknown' } );
$write_system->( 'ghost',   { SYSTEM_NAME => 'ghost',   ROLE => 'none' } );
open( my $broken_fh, '>', "$cmdb_dir/json_confs/broken.json" ) or die $OS_ERROR;
print $broken_fh '[1,2';
close($broken_fh);
$dn->config->{cmdb_dir} = $cmdb_dir;
$dn->config->{cmdb_path} = '$conf_type/$system.$conf_ext';

my $sync_dry = run_cmd( $root, 'cmdb.sync', { dry_run => 1 } );
is_deeply(
    [ sort @{ $sync_dry->{matched} } ],
    [ 'www:web:web-01', 'www:web:web-02' ],
    'sync matches by full name'
);
is_deeply(
    [ sort map { $_->{system} } @{ $sync_dry->{unmatched} } ],
    [ 'www:web:default', 'www:web:ghost' ],
    'unmatched systems'
);
is( $sync_dry->{errors}[0]{system}, 'json_confs/broken.json', 'unreadable system reported' );
is( $schema->resultset('CmdbSystem')->count, 0, 'dry run stored nothing' );
my $synced = run_cmd( $root, 'cmdb.sync', {} );
is( scalar( @{ $synced->{added} } ), 4, 'sync added the systems' );
is_deeply( $synced->{pushed}, [ 'www:web:web-01', 'www:web:web-02' ],
    'a cmdb_push made for the matched instances' );
my $resynced = run_cmd( $root, 'cmdb.sync', {} );
is( scalar( @{ $resynced->{changed} } ), 0, 'sync again changes nothing' );
is_deeply( $resynced->{pushed}, [], 'nor pushes anything' );

# cmdb_push, what is handed out
{
    my $push_job = (
        $schema->resultset('Job')
          ->search( { job_type => 'cmdb_push' }, { order_by => { -desc => 'id' } } )->all
    )[0];
    is_deeply(
        [ sort map { $_->instance->name } $push_job->tasks->all ],
        [ 'web-01', 'web-02' ],
        'a task for each'
    );
    is( $jobs->signatures_required('cmdb_push'), 0, 'not held for signatures' );
    my $web01     = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $system    = $schema->resultset('CmdbSystem')->find( { full_name => 'www:web:web-01' } );
    my $delivered = $daemon->{cmdb}->deliver( $push_job, {}, $web01->id );
    is_deeply(
        [ sort( keys( %{ $delivered->{files} } ) ) ],
        [ 'cmdb.json', 'cmdb.sh', 'cmdb.toml', 'cmdb.yaml' ],
        'every format handed out'
    );
    is( MIME::Base64::decode_base64( $delivered->{files}{'cmdb.sh'} ),
        $system->shell, 'as the generator made it' );
    is( $delivered->{full_name}, 'www:web:web-01', 'with the system' );
    is( $delivered->{revision}, Digest::SHA::sha256_hex( $system->json ), 'and the revision of its JSON' );
    is( $web01->cmdb_pushed, $delivered->{revision}, 'noted as pushed' );
    # An instance ID no system is bound to.
    ok( $daemon->{cmdb}->deliver( $push_job, {}, 0 )->{remove}, 'no system, remove' );

    # only the one changed is pushed, and changed back, again
    my %web01_vars = (
        SYSTEM_NAME => 'web-01',
        snmpd       => { enable => 'yes' },
        ROLE        => 'web',
        SITE        => 'dc2',
        PORTS       => [ 80, 443 ],
        ENABLED     => JSON::true()
    );
    $write_system->( 'web-01', { %web01_vars, NEW => 1 } );
    is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{pushed}, ['www:web:web-01'], 'a changed system pushed' );
    $write_system->( 'web-01', \%web01_vars );
    is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{pushed}, ['www:web:web-01'], 'and changed back' );
    {
        local $dn->config->{cmdb_push} = 0;
        $write_system->( 'web-01', { %web01_vars, NEW => 2 } );
        is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{pushed}, [], 'none with cmdb_push off' );
        $write_system->( 'web-01', \%web01_vars );
        run_cmd( $root, 'cmdb.sync', {} );
    }

    # generated files kept and handed out as the bytes written, UTF-8 or not
    {
        local $dn->config->{cmdb_push} = 0;
        my %written = (
            'json_confs/web-01.json' =>
              qq({"DN_FULL_NAME":"www:web:web-01","MOTD":"caf\xC3\xA9 \xE2\x9C\x93"}),
            'shell_confs/web-01.sh' => "MOTD='caf\xC3\xA9 \xE2\x9C\x93'\nRAW='\xFF'\n",
        );
        foreach my $path ( keys(%written) ) {
            open( my $out, '>:raw', "$cmdb_dir/$path" ) or die $OS_ERROR;
            print $out $written{$path};
            close($out);
        }
        run_cmd( $root, 'cmdb.sync', {} );
        my $bytes_system = $schema->resultset('CmdbSystem')->find( { full_name => 'www:web:web-01' } );
        is( $bytes_system->json, $written{'json_confs/web-01.json'}, 'non-ASCII JSON stored as written' );
        is( $bytes_system->shell, $written{'shell_confs/web-01.sh'}, 'and shell not valid UTF-8' );
        is( $bytes_system->vars->{MOTD}, "caf\x{e9} \x{2713}", 'its vars as text' );
        my ($stored_length) = $schema->storage->dbh->selectrow_array(
            'SELECT octet_length(json) FROM cmdb_systems WHERE full_name = ?',
            undef, 'www:web:web-01' );
        is( $stored_length, length( $written{'json_confs/web-01.json'} ), 'held as those bytes, not encoded again' );
        is( $bytes_system->revision, Digest::SHA::sha256_hex( $written{'json_confs/web-01.json'} ),
            'revision of the bytes' );
        my $bytes_delivered = $daemon->{cmdb}->deliver( $push_job, {}, $web01->id );
        is( MIME::Base64::decode_base64( $bytes_delivered->{files}{'cmdb.json'} ),
            $written{'json_confs/web-01.json'}, 'JSON handed out as written' );
        is( MIME::Base64::decode_base64( $bytes_delivered->{files}{'cmdb.sh'} ),
            $written{'shell_confs/web-01.sh'}, 'shell handed out as written' );
        is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{changed}, [], 'sync again sees no change' );
        $write_system->( 'web-01', \%web01_vars );
        run_cmd( $root, 'cmdb.sync', {} );
    }

    # pulled via polls instead of cmdb_push jobs
    my $revision_of = sub {
        return $schema->resultset('CmdbSystem')->find( { full_name => 'www:web:web-01' } )->revision;
    };
    my $current = $revision_of->();
    is( $current, Digest::SHA::sha256_hex( $system->json ), 'revision kept at sync' );
    $t->post_ok( '/api/v1/poll' => \%web01_auth => json => { cmdb => { revision => undef } } )->status_is(200)
      ->json_is( '/cmdb/revision' => $current, 'a pulling agent told the revision it should have' );
    $web01->discard_changes;
    ok( $web01->cmdb_pull, 'noted as pulling' );
    is( $web01->cmdb_pushed, undef, 'with the revision it has' );
    $t->post_ok( '/api/v1/cmdb' => \%web01_auth )->status_is(200)
      ->json_is( '/full_name' => 'www:web:web-01' )
      ->json_is( '/revision'  => $current, 'fetched as a cmdb_push would hand it out' )
      ->json_has('/files/cmdb.json');
    $t->post_ok( '/api/v1/poll' => \%web01_auth => json => { cmdb => { revision => $current } } )->status_is(200);
    $web01->discard_changes;
    is( $web01->cmdb_pushed, $current, 'what it has noted' );

    $write_system->( 'web-01', { %web01_vars, NEW => 3 } );
    is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{pushed}, [], 'no cmdb_push for a pulling instance' );
    $t->post_ok( '/api/v1/poll' => \%web01_auth => json => { cmdb => { revision => $current } } )
      ->json_is( '/cmdb/revision' => $revision_of->(), 'told of the change on its next poll' );
    {
        local $t->app->dn->config->{cmdb_push} = 0;
        $t->post_ok( '/api/v1/poll' => \%web01_auth => json => { cmdb => { revision => $current } } )
          ->json_hasnt( '/cmdb', 'told nothing with cmdb_push off' );
        $t->post_ok( '/api/v1/cmdb' => \%web01_auth )->status_is(404);
    }

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $t->post_ok( '/api/v1/poll' => \%web01_auth => json => { cmdb => { revision => $revision_of->() } } );
    $t->post_ok( '/api/v1/poll' => \%web01_auth => json => {} )->json_hasnt( '/cmdb', 'nothing for a agent not pulling' );
    $web01->discard_changes;
    ok( !$web01->cmdb_pull, 'and no longer noted as pulling' );
}
is_deeply(
    [
        map { $_->{full_name} }
          @{ run_cmd( $root, 'cmdb.list', { unmatched => 1 } )->{rows} }
    ],
    [ 'www:web:default', 'www:web:ghost' ],
    'cmdb.list unmatched'
);
my $web01_cmdb =
  run_cmd( $root, 'cmdb.show', { name => 'www:web:web-01' } )->{row};
is( $web01_cmdb->{vars}{ROLE}, 'web', 'cmdb.show vars' );
is_deeply(
    $web01_cmdb->{formats},
    [qw(json shell toml yaml)],
    'cmdb.show formats'
);
like(
    run_cmd( $root, 'cmdb.show', { name => 'www:web:web-01', format => 'yaml' } )
      ->{row}{config},
    qr/^ROLE: web$/m,
    'cmdb.show config'
);
ok( !eval { run_cmd( $ops, 'cmdb.list', {} ); 1 },
    'cmdb.list needs its permission' );

# reconciliation, instances with no system and systems with no instance
{
    my %bound = map { $_ => 1 } $schema->resultset('CmdbSystem')
      ->search( { instance_id => { '!=' => undef } } )
      ->get_column('instance_id')->all;
    my $listed = sub {
        return [ sort { $a <=> $b } map { $_->{id} }
              @{ run_cmd( $root, 'instance.list', $_[0] )->{rows} } ];
    };
    my @all_ids = $schema->resultset('Instance')->get_column('id')->all;
    is_deeply(
        $listed->( { cmdb => JSON::true() } ),
        [ sort { $a <=> $b } keys(%bound) ],
        'instance.list cmdb lists the bound instances'
    );
    is_deeply(
        $listed->( { cmdb => JSON::false() } ),
        [ sort { $a <=> $b } grep { !$bound{$_} } @all_ids ],
        'instance.list cmdb false lists the rest'
    );
    my $cmdb_extend = run_cmd( $root, 'extend', {} );
    is_deeply(
        $cmdb_extend->{cmdb},
        { systems => 4, unmatched => 2 },
        'extend counts systems and unmatched ones'
    );
    is(
        $cmdb_extend->{instances}{no_cmdb},
        scalar(@all_ids) - scalar( keys(%bound) ),
        'extend counts instances with no system'
    );
    is( run_cmd( $ops, 'extend', {} )->{cmdb}{unmatched},
        0, 'a scoped extend does not count unmatched systems' );
}

# targeting by CMDB vars
my $var_targets = sub {
    return run_cmd(
        $root,
        'job.create',
        {
            job_type    => 'shell',
            job_details => { run => 'x' },
            var_targets => $_[0],
            dry_run     => 1
        }
    )->{targets};
};
is_deeply(
    $var_targets->( { ROLE => ['web'] } ),
    [ 'www:web:web-01', 'www:web:web-02' ],
    'var target'
);
is_deeply( $var_targets->( { SITE => ['dc*'] } ),
    ['www:web:web-01'], 'var target glob, others lacking it' );
is_deeply( $var_targets->( { ROLE => ['web'], SITE => ['dc2'] } ),
    ['www:web:web-01'], 'every var must match' );
is_deeply(
    $var_targets->( { ROLE => [ 'mail', 'web' ] } ),
    [ 'www:web:web-01', 'www:web:web-02' ],
    'any pattern of a var'
);
is_deeply( $var_targets->( { PORTS => ['443'] } ),
    ['www:web:web-01'], 'var target in a array' );
is_deeply( $var_targets->( { ENABLED => ['1'] } ),
    ['www:web:web-01'], 'var target on a boolean' );
is_deeply( $var_targets->( { 'snmpd.enable' => ['yes'] } ),
    ['www:web:web-01'], 'nested var target' );
is_deeply(
    $var_targets->( { ROLE => ['/^w.b$/'] } ),
    [ 'www:web:web-01', 'www:web:web-02' ],
    'var target regex'
);
ok( !eval { $var_targets->( { 'bad-name' => ['x'] } ); 1 }, 'bad var name' );
ok( !eval { $var_targets->( { ROLE       => [] } ); 1 }, 'var needs patterns' );
is_deeply(
    $names->(
        run_cmd( $root, 'instance.list', { vars => { SITE => ['dc2'] } } )
    ),
    ['www:web:web-01'],
    'instance.list by var'
);
is_deeply(
    $names->(
        run_cmd( $root, 'sneck.list', { vars => { ROLE => ['nope'] } } )
    ),
    [],
    'sneck.list by var'
);
run_cmd(
    $root,
    'template.create',
    {
        name        => 'by-var',
        job_type    => 'shell',
        job_details => { run  => 'x' },
        var_targets => { SITE => ['dc2'] }
    }
);
is_deeply(
    run_cmd( $root, 'job.create', { template => 'by-var', dry_run => 1 } )
      ->{targets},
    ['www:web:web-01'],
    'var targets from a template'
);
run_cmd( $root, 'template.delete', { name => 'by-var' } );
my $var_waiver = run_cmd(
    $root,
    'waiver.create',
    {
        description => 'dc2 only',
        checks      => ['nothing_here'],
        vars        => { SITE => ['dc2'] },
        until       => '2999-01-01'
    }
);
is_deeply(
    [
        map { $_->{full_name} } @{
            $daemon->{waivers}->matched_instances(
                $schema->resultset('ComplianceWaiver')
                  ->find( $var_waiver->{row}{id} )
            )
        }
    ],
    ['www:web:web-01'],
    'waiver by var'
);
run_cmd( $root, 'waiver.delete', { id => $var_waiver->{row}{id} } );

$write_system->(
    'other', { SYSTEM_NAME => 'other', DN_FULL_NAME => 'www:web:web-01' }
);
my $conflict = run_cmd( $root, 'cmdb.sync', { dry_run => 1 } );
is(
    ( grep { $_->{system} eq 'www:web:web-01' } @{ $conflict->{errors} } )[0]{error},
    'is the full name of json_confs/other.json, json_confs/web-01.json',
    'two systems with one full name'
);
$drop_system->('other');

my %cmdb_job = (
    job_type     => 'script',
    job_details  => { script => 'ls', env => { CMDB_SITE => 'mine' } },
    slug_targets => ['www']
);
my $cmdb_both = run_cmd(
    $root,
    'job.create',
    {
        %cmdb_job,
        cmdb_files => { json => 'cmdb.json', yaml => 'hostvars.yaml' },
        cmdb_env   => 1
    }
);
my %cmdb_task = map { $_->{full_name} => $_ } @{ $cmdb_both->{tasks} };
$t->post_ok(
    "/api/v1/task/$cmdb_task{'www:web:web-01'}{id}/pickup" => \%web01_auth )
  ->status_is(200)
  ->json_is( '/job_details/env/CMDB_ROLE'    => 'web' )
  ->json_is( '/job_details/env/CMDB_ENABLED' => 1 )
  ->json_is( '/job_details/env/CMDB_SITE'    => 'mine' )
  ->json_hasnt('/job_details/env/CMDB_PORTS');
my $delivered = $t->tx->res->json->{job_details}{files};
is(
    JSON->new->decode(
        MIME::Base64::decode_base64( $delivered->{'cmdb.json'} )
    )->{ROLE},
    'web',
    'CMDB json file delivered'
);
like(
    MIME::Base64::decode_base64( $delivered->{'hostvars.yaml'} ),
    qr/^SITE: dc2$/m,
    'CMDB yaml file delivered by name'
);

$drop_system->('second');
is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{removed},
    [], 'a config without a full name keeps every system' );
unlink("$cmdb_dir/json_confs/broken.json");
is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{removed},
    ['www:web:web-02'], 'sync removes systems gone from the CMDB' );
ok( !eval { run_cmd( $root, 'job.create', { %cmdb_job, cmdb_env => 1 } ); 1 },
    'missing CMDB system refused' );
like( $EVAL_ERROR, qr/no CMDB system for: www:web:web-02/,
    'refusal names the instance' );
is_deeply(
    run_cmd( $root, 'job.create',
        { %cmdb_job, cmdb_env => 1, allow_missing_cmdb => 1, dry_run => 1 } )
      ->{cmdb_without},
    ['www:web:web-02'],
    'allow_missing_cmdb'
);
is_deeply(
    run_cmd( $root, 'job.create',
        { %cmdb_job, cmdb_env => 1, default_cmdb => 'www:web:default', dry_run => 1 } )
      ->{cmdb_default},
    ['www:web:web-02'],
    'default_cmdb'
);
my $skipping_cmdb = run_cmd( $root, 'job.create',
    { %cmdb_job, cmdb_env => 1, default_cmdb => 'www:web:nope', dry_run => 1 } );
is_deeply( $skipping_cmdb->{cmdb_skipped},
    ['www:web:web-02'], 'missing default skips' );
is_deeply( $skipping_cmdb->{targets}, ['www:web:web-01'], 'skipped left out' );
is_deeply(
    run_cmd(
        $root,
        'job.create',
        {
            %cmdb_job,
            cmdb_env           => 1,
            default_cmdb       => 'www:web:nope',
            allow_missing_cmdb => 1,
            dry_run            => 1
        }
    )->{cmdb_without},
    ['www:web:web-02'],
    'missing default with allow_missing_cmdb goes without'
);
my $default_job = run_cmd(
    $root,
    'job.create',
    {
        %cmdb_job,
        slug_targets     => [],
        instance_targets => ['web-02'],
        cmdb_env         => 1,
        default_cmdb     => 'www:web:default'
    }
);
$t->post_ok(
    "/api/v1/task/$default_job->{tasks}[0]{id}/pickup" => \%web02_auth )
  ->status_is(200)
  ->json_is( '/job_details/env/CMDB_ROLE' => 'unknown' );

ok(
    !eval {
        run_cmd(
            $root,
            'job.create',
            {
                job_type         => 'shell',
                job_details      => { run => 'x' },
                instance_targets => ['web-01'],
                cmdb_files       => { json => 'a.json' }
            }
        );
        1;
    },
    'cmdb_files not for shell jobs'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %cmdb_job, cmdb_files => { xml => 'a.xml' } } );
        1;
    },
    'unknown CMDB format'
);
ok(
    !eval {
        run_cmd(
            $root,
            'job.create',
            {
                %cmdb_job,
                job_details => { script => 'ls', files => { 'a.json' => '' } },
                cmdb_files  => { json   => 'a.json' },
                allow_missing_cmdb => 1
            }
        );
        1;
    },
    'CMDB file clashing with a job file'
);
run_cmd( $root, 'template.create',
    { name => 'with-cmdb', %cmdb_job, cmdb_env => 1, allow_missing_cmdb => 1 }
);
is(
    run_cmd( $root, 'job.create', { template => 'with-cmdb', dry_run => 1 } )
      ->{values}{allow_missing_cmdb},
    1,
    'CMDB values from a template'
);
run_cmd( $root, 'template.delete', { name => 'with-cmdb' } );
run_cmd( $root, 'job.cancel',      { id   => $_ } )
  foreach ( map { $_->{row}{id} } $cmdb_both, $default_job );
$dn->config->{cmdb_dir} = '';

# agent job type allowlists
$t->post_ok( '/api/v1/poll' => \%web02_auth => json =>
      { job_types => [ 'inventory', 'sneck_fetch' ] } )->status_is(200);
is_deeply(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{job_types},
    [ 'inventory', 'sneck_fetch' ],
    'job_types stored'
);
my $refused_dry = run_cmd(
    $root,
    'job.create',
    {
        job_type     => 'shell',
        job_details  => { run => 'x' },
        slug_targets => ['www'],
        dry_run      => 1
    }
);
is_deeply( $refused_dry->{refusing},
    ['www:web:web-02'], 'dry run lists refusing agents' );
is_deeply( $refused_dry->{targets},
    ['www:web:web-01'], 'refusing agents left out' );
is_deeply(
    run_cmd( $root, 'job.create',
        { job_type => 'inventory', slug_targets => ['www'], dry_run => 1 } )
      ->{targets},
    [ 'www:web:web-01', 'www:web:web-02' ],
    'allowed job types still go'
);
$t->post_ok(
    '/api/v1/poll' => \%web02_auth => json => { job_types => ['rm_rf'] } )
  ->status_is(200);
is_deeply(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{job_types},
    [ 'inventory', 'sneck_fetch' ],
    'bad job_types ignored'
);
$t->post_ok( '/api/v1/poll' => \%web02_auth => json => {} )->status_is(200);
ok(
    defined(
        run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
          ->{row}{job_types}
    ),
    'old agents leave it alone'
);
$t->post_ok( '/api/v1/poll' => \%web02_auth => json => { job_types => undef } )
  ->status_is(200);
is(
    run_cmd( $root, 'instance.show', { name => 'www:web:web-02' } )
      ->{row}{job_types},
    undef,
    'job_types cleared'
);

# packages and vulnerabilities
my @hardware =
  qw(cpus memory_modules pci_devices usb_devices block_devices network_interfaces ip_addresses
  partitions filesystems storage_pools storage_controllers oslvms virtual_machines);
my $push_packages = sub {
    my ( $auth, $name, $packages, $vulns, %system ) = @_;
    my $current =
      run_cmd( $root, 'inventory.show', { name => $name, type => 'system' } )
      ->{system} // {};
    my %report = (
        format_version => 1,
        system         => { %{$current}, %system },
        packages       => $packages,
        skipped        => [@hardware],
    );
    if ( defined($vulns) ) {
        $report{vulnerabilities} = $vulns;
    }
    else {
        push( @{ $report{skipped} }, 'vulnerabilities' );
    }
    $t->post_ok( '/api/v1/inventory' => $auth => json => \%report )
      ->status_is(200);
}; ## end $push_packages = sub
$push_packages->(
    \%web01_auth,
    'www:web:web-01',
    [
        {
            name    => 'openssl',
            version => '3.0.13,1',
            arch    => 'FreeBSD:14:amd64',
            origin  => 'security/openssl',
            manager => 'pkg'
        },
        {
            name    => 'curl',
            version => '8.4.0',
            arch    => 'FreeBSD:14:amd64',
            origin  => 'ftp/curl',
            manager => 'pkg'
        },
    ],
    [
        {
            package => 'curl',
            version => '8.4.0',
            vuln_id => '1f4d1a0b-9e01-11ee-a6fb-6cc21735f730',
            cves    => 'CVE-2023-46218,CVE-2023-46219',
            summary => 'curl -- multiple vulnerabilities'
        }
    ],
    pending_updates => 4,
    vuln_source     => 'pkg audit',
    vuln_db_time    => time - 7200,
);
$push_packages->(
    \%web02_auth,
    'www:web:web-02',
    [
        {
            name    => 'openssl',
            version => '3.0.15,1',
            arch    => 'FreeBSD:14:amd64',
            origin  => 'security/openssl',
            manager => 'pkg'
        }
    ],
    undef
);
is_deeply(
    [
        map { $_->{full_name} } @{
            run_cmd( $root, 'package.list', { names => ['openssl'] } )->{rows}
        }
    ],
    [ 'www:web:web-01', 'www:web:web-02' ],
    'package.list by name'
);
is_deeply(
    [
        map { $_->{full_name} } @{
            run_cmd( $root, 'package.list',
                { names => ['openssl'], version => '<3.0.14' } )->{rows}
        }
    ],
    ['www:web:web-01'],
    'package.list by version, ignoring the epoch'
);
is_deeply(
    [
        map { $_->{full_name} } @{
            run_cmd(
                $root, 'package.list',
                { names => ['open*'], version => '3.0.15*' }
            )->{rows}
        }
    ],
    ['www:web:web-02'],
    'package.list by version pattern'
);
is_deeply(
    run_cmd( $root, 'package.summary', { names => ['openssl'] } )->{rows},
    [
        { name => 'openssl', version => '3.0.15,1', instances => 1, oslvms => 0 },
        { name => 'openssl', version => '3.0.13,1', instances => 1, oslvms => 0 }
    ],
    'package.summary newest first'
);
ok( !eval { run_cmd( $root, 'package.list', { version => '/(/' } ); 1 },
    'bad version filter' );
my $package_export =
  run_cmd( $root, 'package.export', { slugs => ['www'] } )->{instances};
is_deeply(
    [ map { $_->{full_name} } @{$package_export} ],
    [ 'www:web:web-01', 'www:web:web-02' ],
    'package.export instances'
);
ok( scalar( @{ $package_export->[0]{vulnerabilities} } ) >= 1,
    'package.export vulnerabilities' );
is( $package_export->[1]{packages}[0]{name},
    'openssl', 'package.export packages' );
ok( exists( $package_export->[0]{os_release} ), 'package.export system info' );
ok(
    defined(
        Monitoring::Sneck::DangerNoodle::SBOM::cyclonedx( $package_export,
            combined => 1 )->{components}[1]
    ),
    'package.export feeds the SBOM'
);
my $vuln_summary = run_cmd( $root, 'vuln.summary', { slugs => ['www'] } );
is( $vuln_summary->{vulnerable},       1, 'vuln.summary vulnerable' );
is( $vuln_summary->{checked},          1, 'vuln.summary checked' );
is( $vuln_summary->{unchecked},        1, 'vuln.summary unchecked, not clean' );
is( $vuln_summary->{rows}[0]{package}, 'curl', 'vuln.summary rows' );
is_deeply(
    [
        map { $_->{full_name} } @{
            run_cmd( $root, 'vuln.list', { cves => ['CVE-2023-46219'] } )
              ->{rows}
        }
    ],
    ['www:web:web-01'],
    'vuln.list by CVE'
);
is_deeply( run_cmd( $root, 'vuln.list', { packages => ['openssl'] } )->{rows},
    [], 'vuln.list by package' );
my $package_counts = run_cmd( $root, 'extend', {} )->{packages};
is( $package_counts->{vulnerable},      1, 'extend vulnerable instances' );
is( $package_counts->{pending_updates}, 4, 'extend pending updates' );
ok( $package_counts->{vuln_db_oldest} >= 7200, 'extend vuln db age' );

# vulnerability exceptions
my %curl_exception = (
    description => 'curl only used offline',
    until       => '2099-01-01',
    cves        => ['CVE-2023-46219']
);
ok(
    !eval {
        run_cmd( $root, 'vuln_exception.create',
            { description => 'x', until => '2099-01-01' } );
        1;
    },
    'exception needs a finding pattern'
);
ok(
    !eval {
        run_cmd( $root, 'vuln_exception.create',
            { %curl_exception, justification => 'code_not_present' } );
        1;
    },
    'justification only when not affected'
);
ok( !eval { run_cmd( $ops, 'vuln_exception.create', \%curl_exception ); 1 },
    'exception create needs the permission' );
my $vuln_exception = run_cmd( $root, 'vuln_exception.create',
    { %curl_exception, slugs => ['www'], ticket_id => 'OPS-1' } )->{row};
is( $vuln_exception->{covering}, 1,          'exception covers the finding' );
is( $vuln_exception->{state},    'accepted', 'accepted by default' );
my ($excepted) =
  @{ run_cmd( $root, 'vuln.list', { slugs => ['www'] } )->{rows} };
is( $excepted->{exception_id},
    $vuln_exception->{id}, 'vuln.list shows the exception' );
is(
    $excepted->{exception_description},
    'curl only used offline',
    'vuln.list shows why'
);
is_deeply(
    run_cmd( $root, 'vuln.list',
        { slugs => ['www'], accepted => JSON::false() } )->{rows},
    [],
    'vuln.list leaving out accepted'
);
my $excepted_summary = run_cmd( $root, 'vuln.summary', { slugs => ['www'] } );
is( $excepted_summary->{vulnerable}, 0, 'accepted findings leave the summary' );
is( $excepted_summary->{accepted},   1, 'and are counted' );
my $excepted_counts = run_cmd( $root, 'extend', {} )->{packages};
is( $excepted_counts->{vulnerabilities},
    0, 'accepted findings leave the extend counts' );
is( $excepted_counts->{accepted}, 1, 'extend counts accepted' );
is(
    run_cmd( $root, 'package.export', { slugs => ['www'] } )
      ->{instances}[0]{vulnerabilities}[0]{exception_state},
    'accepted',
    'package.export has the exception'
);
my $edited_exception = run_cmd(
    $root,
    'vuln_exception.edit',
    {
        id            => $vuln_exception->{id},
        state         => 'not_affected',
        justification => 'code_not_reachable'
    }
)->{row};
is( $edited_exception->{justification}, 'code_not_reachable',
    'exception edit' );
is( run_cmd( $root, 'vuln.summary', { slugs => ['www'] } )->{not_affected},
    1, 'not affected counted' );
is(
    scalar(
        @{
            run_cmd(
                $root, 'vuln_exception.history',
                { id => $vuln_exception->{id} }
            )->{rows}
        }
    ),
    2,
    'exception history'
);
is(
    run_cmd( $root, 'vuln_exception.show', { id => $vuln_exception->{id} } )
      ->{covering}[0]{full_name},
    'www:web:web-01',
    'exception show'
);
my $exception_export =
  run_cmd( $root, 'config.export', { types => ['vuln_exceptions'] } );
is( scalar( @{ $exception_export->{vuln_exceptions} } ),
    1, 'exceptions exported' );
is(
    run_cmd( $root, 'config.import',
        { data => $exception_export, dry_run => 1 } )
      ->{vuln_exceptions}{unchanged},
    1,
    'exception import unchanged'
);
run_cmd( $root, 'vuln_exception.delete', { id => $vuln_exception->{id} } );
is( run_cmd( $root, 'vuln.summary', { slugs => ['www'] } )->{vulnerable},
    1, 'deleted exception stops covering' );

# SLAs
$schema->resultset('InvAreaVulnerabilities')
  ->search( { package => 'curl', present => 1 } )
  ->update(
    { severity => 'critical', first_seen => \q{now() - interval '10 days'} } );
my ($overdue_row) = @{
    run_cmd(
        $root, 'vuln.list', { slugs => ['www'], overdue => JSON::true() }
    )->{rows}
};
is( $overdue_row->{sla},   7,     'vuln.list SLA' );
is( $overdue_row->{group}, 'web', 'vuln.list group' );
ok( $overdue_row->{age} >= 10 * 86400, 'vuln.list age from first seen' );
is_deeply(
    run_cmd( $root, 'vuln.list',
        { slugs => ['www'], overdue => JSON::false() } )->{rows},
    [],
    'vuln.list not overdue'
);
is( run_cmd( $root, 'vuln.summary', { slugs => ['www'] } )->{overdue},
    1, 'vuln.summary overdue' );
my $sla_counts = run_cmd( $root, 'extend', {} )->{packages};
is( $sla_counts->{overdue},          1, 'extend overdue' );
is( $sla_counts->{overdue_critical}, 1, 'extend overdue per severity' );
$push_packages->(
    \%web01_auth,
    'www:web:web-01',
    [
        {
            name    => 'curl',
            version => '8.5.0',
            arch    => 'FreeBSD:14:amd64',
            manager => 'pkg'
        }
    ],
    [],
    vuln_source => 'pkg audit'
);
is_deeply( run_cmd( $root, 'vuln.list', { slugs => ['www'] } )->{rows},
    [], 'fixed vulnerabilities go away' );
my $mttr = run_cmd( $root, 'vuln.mttr', { slugs => ['www'] } );
my ($critical_mttr) =
  grep { $_->{severity} eq 'critical' && !defined( $_->{group} ) }
  @{ $mttr->{rows} };
is( $critical_mttr->{fixed}, 1, 'vuln.mttr fixed count' );
ok(
    $critical_mttr->{mean} >= 10 * 86400,
    'vuln.mttr from first seen to removed'
);
ok( scalar( grep { ( $_->{group} // '' ) eq 'web' } @{ $mttr->{rows} } ),
    'vuln.mttr per group' );
ok( run_cmd( $root, 'extend', {} )->{packages}{mttr_critical} >= 10 * 86400,
    'extend mttr' );
is_deeply( run_cmd( $root, 'vuln.mttr', { slugs => ['nope'] } )->{rows},
    [], 'vuln.mttr nothing matching' );
is(
    scalar(
        @{
            run_cmd( $root, 'vuln.list', { slugs => ['www'], removed => 1 } )
              ->{rows}
        }
    ),
    1,
    'and are kept as removed'
);
is_deeply(
    [
        map { $_->{version} }
          @{ run_cmd( $root, 'package.list', { names => ['curl'] } )->{rows} }
    ],
    ['8.5.0'],
    'package upgraded'
);
$push_packages->(
    \%web02_auth,
    'www:web:web-02',
    [
        {
            name    => 'libcrypto3',
            version => '3.3.2-r0',
            arch    => 'x86_64',
            origin  => 'openssl',
            manager => 'apk'
        }
    ],
    [
        {
            package       => 'libcrypto3',
            version       => '3.3.2-r0',
            vuln_id       => 'CVE-2024-9143',
            cves          => 'CVE-2024-9143',
            severity      => 'low',
            fixed_version => '3.3.2-r1',
            source        => 'trivy'
        },
        map( { {
                    package       => 'org.apache.logging.log4j:log4j-core',
                    version       => '2.14.1',
                    vuln_id       => 'CVE-2021-44228',
                    cves          => 'CVE-2021-44228',
                    severity      => 'critical',
                    fixed_version => '2.15.0',
                    source        => 'trivy',
                    target        => $_,
            } } 'opt/a/log4j-core-2.14.1.jar',
            'opt/b/log4j-core-2.14.1.jar' ),
        {
            package  => 'org.example:thing',
            version  => '1.0',
            vuln_id  => 'GHSA-xxxx-yyyy-zzzz',
            severity => 'medium',
            source   => 'trivy',
            target   => 'opt/c/thing.jar'
        },
    ],
    vuln_source     => 'trivy',
    trivy_db_time   => time - 3600,
    trivy_scan_time => time - 60,
);
my $trivy_rows =
  run_cmd( $root, 'vuln.list', { instances => ['web-02'] } )->{rows};
is( scalar( @{$trivy_rows} ), 4, 'the same CVE in two files is two findings' );
is(
    (
        grep { ( $_->{target} // '' ) eq 'opt/a/log4j-core-2.14.1.jar' }
          @{$trivy_rows}
    )[0]{severity},
    'critical',
    'severity stored'
);
is(
    scalar(
        @{
            run_cmd( $root, 'vuln.list',
                { instances => ['web-02'], severities => ['critical'] } )
              ->{rows}
        }
    ),
    2,
    'vuln.list by severity'
);
is(
    scalar(
        @{
            run_cmd(
                $root, 'vuln.list',
                { instances => ['web-02'], fixable => 1 }
            )->{rows}
        }
    ),
    3,
    'vuln.list fixable'
);
is(
    scalar(
        @{
            run_cmd( $root, 'vuln.list',
                { instances => ['web-02'], severities => ['unknown'] } )->{rows}
        }
    ),
    0,
    'vuln.list unknown severity'
);
{
    # severities as some scanners give them, capitalized or their own
    my $crypto = $schema->resultset('InvAreaVulnerabilities')->search( { package => 'libcrypto3' } );
    my $count_of = sub {
        return scalar( @{ run_cmd( $root, 'vuln.list', { instances => ['web-02'], severities => [ $_[0] ] } )->{rows} } );
    };
    $crypto->update( { severity => 'Low' } );
    is( $count_of->('low'), 1, 'severity filter ignores case' );
    $crypto->update( { severity => 'Important' } );
    is( $count_of->('unknown'), 1, 'a severity of its own is unknown' );
    $crypto->update( { severity => 'low' } );
}
is( scalar( @{ run_cmd( $root, 'vuln.list', { instances => ['web-02'], cves => ['GHSA-*'] } )->{rows} } ),
    1, '--cve matches the ID of a finding with no CVEs' );
ok( !eval { run_cmd( $root, 'vuln.list', { severities => ['dire'] } ); 1 },
    'bad severity' );
my $trivy_summary =
  run_cmd( $root, 'vuln.summary', { instances => ['web-02'] } )->{rows};
is( $trivy_summary->[0]{severity}, 'critical', 'vuln.summary worst first' );
is( $trivy_summary->[0]{instances},
    1, 'vuln.summary counts each instance once' );
my $trivy_counts = run_cmd( $root, 'extend', {} )->{packages};
is( $trivy_counts->{critical}, 2, 'extend counts by severity' );
ok( $trivy_counts->{fixable} >= 3,            'extend fixable' );
ok( $trivy_counts->{trivy_db_oldest} >= 3600, 'extend Trivy database age' );

# vuln fix
my $fix_dry =
  run_cmd( $root, 'vuln.fix', { instances => ['web-02'], dry_run => 1 } );
is_deeply(
    $fix_dry->{packages},
    { 'www:web:web-02' => ['libcrypto3'] },
    'vuln.fix packages to upgrade'
);
is_deeply( $fix_dry->{targets}, ['www:web:web-02'],
    'vuln.fix only the affected instances' );
is(
    scalar( grep { $_->{why} =~ /language package/ } @{ $fix_dry->{skipped} } ),
    3,
    'language packages left out'
);
is_deeply( $fix_dry->{values}{job_details}{packages},
    ['libcrypto3'], 'vuln.fix job details' );
is_deeply( $fix_dry->{needs_allow_full}, [], 'no Arch' );
ok( !eval { run_cmd( $root, 'vuln.fix', { cves => ['CVE-1999-0001'] } ); 1 },
    'nothing to fix' );
ok( !eval { run_cmd( $ops, 'vuln.fix', { instances => ['web-02'] } ); 1 },
    'vuln.fix needs job.create.package_upgrade' );
my $fix = run_cmd( $root, 'vuln.fix',
    { instances => ['web-02'], update_db => 1, ticket_id => 'OPS-9' } );
is( $fix->{row}{job_type}, 'package_upgrade', 'package_upgrade job' );
is_deeply(
    $fix->{row}{job_details},
    { packages => ['libcrypto3'], update_db => JSON::true() },
    'its details'
);
is( scalar( @{ $fix->{tasks} } ), 1, 'one task' );
is(
    $fix->{row}{description},
    'vuln fix for CVE-2024-9143',
    'description names what it fixes'
);
is( $fix->{row}{ticket_id}, 'OPS-9', 'ticket kept' );
run_cmd( $root, 'job.cancel', { id => $fix->{row}{id} } );
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { job_type => 'package_upgrade', instance_targets => ['web-01'] } );
        1;
    },
    'package_upgrade needs packages or full'
);
is(
    run_cmd(
        $root,
        'job.create',
        {
            job_type         => 'package_upgrade',
            job_details      => { full => 1 },
            instance_targets => ['web-01'],
            dry_run          => 1
        }
    )->{values}{job_details}{full},
    JSON::true(),
    'full upgrade'
);

# package jobs, a permission per action
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'job.create.package.refresh',
        nss_groups => ['ops'],
        instances  => ['web-01']
    }
);
my %package_job =
  ( job_type => 'package', instance_targets => ['web-01'], dry_run => 1 );
is(
    run_cmd( $ops, 'job.create',
        { %package_job, job_details => { action => 'refresh' } } )
      ->{values}{job_details}{action},
    'refresh',
    'refresh allowed by its own permission'
);
ok(
    !eval {
        run_cmd(
            $ops,
            'job.create',
            {
                %package_job,
                job_details => { action => 'install', packages => ['tmux'] }
            }
        );
        1;
    },
    'install needs job.create.package.install'
);
like(
    $EVAL_ERROR,
    qr/job\.create\.package\.install/,
    'denied naming the action permission'
);
is(
    run_cmd(
        $root,
        'job.create',
        {
            %package_job,
            job_details =>
              { action => 'remove', packages => ['telnet'], dry_run => 1 }
        }
    )->{values}{job_details}{dry_run},
    JSON::true(),
    'simulated remove'
);
ok(
    !eval {
        run_cmd( $root, 'job.create',
            { %package_job, job_details => { action => 'install' } } );
        1;
    },
    'install needs packages'
);

# service jobs, a permission per action
run_cmd(
    $root,
    'acl.create',
    {
        permission => 'job.create.service.restart',
        nss_groups => ['ops'],
        instances  => ['web-01']
    }
);
my %service_job =
  ( job_type => 'service', instance_targets => ['web-01'], dry_run => 1 );
is(
    run_cmd(
        $ops,
        'job.create',
        {
            %service_job,
            job_details => { action => 'restart', services => ['nginx'] }
        }
    )->{values}{job_details}{action},
    'restart',
    'restart allowed by its own permission'
);
ok(
    !eval {
        run_cmd(
            $ops,
            'job.create',
            {
                %service_job,
                job_details => { action => 'stop', services => ['nginx'] }
            }
        );
        1;
    },
    'stop needs job.create.service.stop'
);
like(
    $EVAL_ERROR,
    qr/job\.create\.service\.stop/,
    'denied naming the service action permission'
);

# packages and vulnerabilities inside OSLVMs
my $oslvm_push = sub {
    my (%sections) = @_;
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    return $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [ @hardware, 'packages', 'vulnerabilities' ],
            %sections
        }
    )->status_is(200);
}; ## end $oslvm_push = sub
my $host_packages = sub {
    return scalar(
        @{
            run_cmd(
                $root, 'package.list',
                { instances => ['web-01'], host => 1 }
            )->{rows}
        }
    );
};
my $host_before   = $host_packages->();
my $extend_before = run_cmd( $root, 'extend', {} )->{packages};
my %jail_package  = ( arch => 'FreeBSD:14:amd64', manager => 'pkg' );
my @jail_packages = (
    {
        %jail_package,
        oslvm   => 'jail/www',
        name    => 'nginx',
        version => '1.26.1',
        origin  => 'www/nginx'
    },
    {
        %jail_package,
        oslvm   => 'jail/www',
        name    => 'openssl',
        version => '3.0.13,1',
        origin  => 'security/openssl'
    },
    {
        %jail_package,
        oslvm   => 'jail/db',
        name    => 'postgresql17-server',
        version => '17.0',
        origin  => 'databases/postgresql17-server'
    },
    { name => 'nowhere', version => '1' },
);
my @jail_vulns = (
    {
        oslvm         => 'jail/www',
        package       => 'nginx',
        version       => '1.26.1',
        vuln_id       => 'aaaa1111-0000-11ef-0000-000000000001',
        cves          => 'CVE-2026-1001',
        summary       => 'nginx -- test',
        fixed_version => '1.26.2'
    },
    {
        oslvm         => 'jail/db',
        package       => 'postgresql17-server',
        version       => '17.0',
        vuln_id       => 'aaaa1111-0000-11ef-0000-000000000002',
        cves          => 'CVE-2026-1002',
        summary       => 'postgresql -- test',
        fixed_version => '17.1'
    },
);
$oslvm_push->(
    oslvm_packages        => \@jail_packages,
    oslvm_vulnerabilities => \@jail_vulns
)->json_is(
    '/changes/oslvm_packages/added' => 3,
    'items without a oslvm dropped'
)->json_is( '/changes/oslvm_vulnerabilities/added' => 2 );
is( $host_packages->(), $host_before, 'host packages untouched' );
is(
    scalar(
        @{
            run_cmd(
                $root, 'package.list',
                { instances => ['web-01'], host => 0 }
            )->{rows}
        }
    ),
    3,
    'package.list only inside OSLVMs'
);
is(
    scalar(
        @{
            run_cmd( $root, 'package.list',
                { instances => ['web-01'], oslvms => ['jail/www'] } )->{rows}
        }
    ),
    2,
    'package.list by OSLVM pattern'
);
my $nginx_summary =
  run_cmd( $root, 'package.summary', { names => ['nginx'] } )->{rows}[0];
is_deeply(
    [ @{$nginx_summary}{qw(instances oslvms)} ],
    [ 1, 1 ],
    'package.summary counts OSLVMs'
);
my $shown = run_cmd( $root, 'inventory.show', { name => 'www:web:web-01' } );
is( scalar( @{ $shown->{oslvm_packages} } ),
    3, 'inventory.show oslvm_packages' );
ok( !grep( { defined( $_->{oslvm} ) } @{ $shown->{packages} } ),
    'inventory.show packages are the host own' );
my $package_history = run_cmd( $root, 'inventory.history',
    { name => 'www:web:web-01', type => 'packages' } )->{rows};
ok(
    !grep( { defined( ( $_->{new} // $_->{old} )->{oslvm} ) }
        @{$package_history} ),
    'packages history leaves out OSLVMs'
);
ok(
    scalar(
        @{
            run_cmd( $root, 'inventory.history',
                { name => 'www:web:web-01', type => 'oslvm_packages' } )->{rows}
        }
    ) >= 3,
    'oslvm_packages history'
);

my $jail_vuln_rows =
  run_cmd( $root, 'vuln.list', { oslvms => ['jail/*'] } )->{rows};
is_deeply(
    [ sort( map { $_->{oslvm} } @{$jail_vuln_rows} ) ],
    [ 'jail/db', 'jail/www' ],
    'vuln.list in jails'
);
is(
    run_cmd( $root, 'vuln.summary', { cves => ['CVE-2026-1001'] } )
      ->{rows}[0]{oslvms},
    1,
    'vuln.summary OSLVMs'
);
my $extend_after = run_cmd( $root, 'extend', {} )->{packages};
is(
    $extend_after->{vulnerabilities},
    $extend_before->{vulnerabilities},
    'extend counts stay the host own'
);
is(
    $extend_after->{oslvm_vulnerabilities} -
      $extend_before->{oslvm_vulnerabilities},
    2,
    'extend OSLVM findings'
);
is( $extend_after->{oslvms_vulnerable}, 2, 'extend OSLVMs vulnerable' );

my $other_jail = run_cmd(
    $root,
    'vuln_exception.create',
    {
        cves        => ['CVE-2026-1001'],
        oslvms      => ['jail/db'],
        description => 'not that jail',
        until       => '2099-01-01'
    }
);
my $this_jail = run_cmd(
    $root,
    'vuln_exception.create',
    {
        cves        => ['CVE-2026-1001'],
        oslvms      => ['jail/www'],
        description => 'this jail',
        until       => '2099-01-01'
    }
);
my ($nginx_finding) =
  @{ run_cmd( $root, 'vuln.list', { cves => ['CVE-2026-1001'] } )->{rows} };
is(
    $nginx_finding->{exception_id},
    $this_jail->{row}{id},
    'exception scoped to a OSLVM'
);
is_deeply(
    [
        map { $_->{oslvm} } @{
            run_cmd(
                $root, 'vuln_exception.show',
                { id => $this_jail->{row}{id} }
            )->{covering}
        }
    ],
    ['jail/www'],
    'exception covering shows the OSLVM'
);
run_cmd( $root, 'vuln_exception.delete', { id => $_->{row}{id} } )
  foreach ( $other_jail, $this_jail );

my $jail_fix = run_cmd( $root, 'vuln.fix',
    { instances => ['web-01'], oslvms => ['jail/*'], dry_run => 1 } );
is_deeply(
    $jail_fix->{jails},
    { 'www:web:web-01' => { www => ['nginx'], db => ['postgresql17-server'] } },
    'vuln.fix upgrades inside the jails'
);
is_deeply(
    $jail_fix->{values}{job_details},
    {
        packages => [],
        jails    => { www => ['nginx'], db => ['postgresql17-server'] }
    },
    'vuln.fix jail job details'
);

# A jail that could not be collected is left alone, one no longer
# reported has its packages removed.
$oslvm_push->(
    oslvm_packages        => [ $jail_packages[1] ],
    oslvm_vulnerabilities => [],
    skipped_oslvms        => ['jail/db']
  )
  ->json_is( '/changes/oslvm_packages/removed'        => 1 )
  ->json_is( '/changes/oslvm_vulnerabilities/removed' => 1 );
is_deeply(
    [
        sort( map { $_->{name} } @{
                run_cmd(
                    $root, 'package.list',
                    { instances => ['web-01'], host => 0 }
                )->{rows}
        } )
    ],
    [ 'openssl', 'postgresql17-server' ],
    'skipped jail kept'
);

# Jails not read this time, as jls failed, so nothing inside any is known.
$oslvm_push->(
    oslvm_packages        => [],
    oslvm_vulnerabilities => [],
    partial               => { oslvms => ['jail'] }
  )
  ->json_is( '/changes/oslvm_packages/removed'        => 0 )
  ->json_is( '/changes/oslvm_vulnerabilities/removed' => 0 );
$oslvm_push->(
    oslvm_packages        => [],
    oslvm_vulnerabilities => [],
    partial               => { oslvms => ['docker'] }
)->json_is( '/changes/oslvm_packages/removed' => 2, 'another kind not read, the jail packages gone' );
$oslvm_push->(
    oslvm_packages        => [ @jail_packages[ 1, 2 ] ],
    oslvm_vulnerabilities => [],
)->json_is( '/changes/oslvm_packages/added' => 0, 'put back' );
$oslvm_push->( oslvm_packages => [], oslvm_vulnerabilities => [] )
  ->json_is( '/changes/oslvm_packages/removed' => 2 );
is( $host_packages->(), $host_before, 'host packages still untouched' );

# services, the host's and inside OSLVMs, sharing a table
$oslvm_push->(
    services => [
        {
            name    => 'sshd',
            enabled => 1,
            running => 1,
            vars    => { sshd_flags => '-4' }
        },
        {
            name        => 'nginx',
            enabled     => 1,
            running     => 0,
            vars        => { nginx_flags => '-q' },
            hidden_vars => 'nginx_password'
        }
    ],
    oslvm_services =>
      [ { oslvm => 'jail/www', name => 'nginx', enabled => 1, running => 1 } ],
  )
  ->json_is( '/changes/services/added'       => 2 )
  ->json_is( '/changes/oslvm_services/added' => 1 );
$shown = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'services' } );
is_deeply(
    [ sort( map { $_->{name} } @{ $shown->{services} } ) ],
    [ 'nginx', 'sshd' ],
    'host services'
);
my %shown_services = map { $_->{name} => $_ } @{ $shown->{services} };
is_deeply( $shown_services{sshd}{vars}, { sshd_flags => '-4' },
    'service vars stored as a hash' );
is( $shown_services{nginx}{hidden_vars},
    'nginx_password', 'hidden vars stored' );
$oslvm_push->(
    services => [
        {
            name    => 'sshd',
            enabled => 1,
            running => 1,
            vars    => { sshd_flags => '-4' }
        }
    ],
    skipped_oslvm_services => ['jail/www'],
  )
  ->json_is( '/changes/services/removed'       => 1 )
  ->json_is( '/changes/oslvm_services/removed' => 0 );
is(
    scalar(
        @{
            run_cmd( $root, 'inventory.show',
                { name => 'www:web:web-01', type => 'oslvm_services' } )
              ->{oslvm_services}
        }
    ),
    1,
    'skipped OSLVM services left alone'
);

# stale, services running replaced binaries or libraries, and every
# stale process
$oslvm_push->(
    services => [
        {
            name        => 'sshd',
            enabled     => 1,
            rcvar       => 'sshd_enable',
            any_vars    => 'foo',
            running     => 1,
            stale       => 1,
            stale_files => '/usr/lib/libssl.so.3',
            vars        => { sshd_flags => '-4' }
        }
    ],
    stale_processes => [
        { pid => 812, command => 'sshd', username => 'root', files => '/usr/lib/libssl.so.3', service => 'sshd' },
        { pid => 900, command => 'vim',  username => 'jdoe', files => '/usr/bin/vim' },
    ],
    skipped_oslvm_services => ['jail/www'],
)->json_is( '/changes/stale_processes/added' => 2 );
is_deeply(
    [
        map { $_->{name} . ' ' . $_->{stale} . ' ' . $_->{stale_files} }
          @{ run_cmd( $root, 'inventory.show', { name => 'www:web:web-01', type => 'services' } )->{services} }
    ],
    ['sshd 1 /usr/lib/libssl.so.3'],
    'stale services stored'
);
is( run_cmd( $root, 'inventory.show', { name => 'www:web:web-01', type => 'services' } )->{services}[0]{rcvar},
    'sshd_enable', 'rcvar stored' );
is( run_cmd( $root, 'inventory.show', { name => 'www:web:web-01', type => 'services' } )->{services}[0]{any_vars},
    'foo', 'any_vars stored' );
is_deeply(
    [
        map { $_->{command} . ' ' . ( $_->{service} // '-' ) } @{
            run_cmd( $root, 'inventory.show', { name => 'www:web:web-01', type => 'stale_processes' } )
              ->{stale_processes}
        }
    ],
    [ 'sshd sshd', 'vim -' ],
    'stale processes stored'
);
is_deeply(
    [ map { $_->{full_name} } @{ run_cmd( $root, 'instance.list', { iwhere => ['services=stale=1'] } )->{rows} } ],
    ['www:web:web-01'],
    'iwhere finds instances with a stale service'
);
is_deeply(
    [ @{ run_cmd( $root, 'extend', {} )->{instances} }{qw(stale_services stale_processes)} ],
    [ 1, 1 ],
    'extend counts instances with stale services and processes'
);

# drift, the state the CMDB wants against the services in the inventory
my %web01_vars = (
    SYSTEM_NAME => 'web-01',
    snmpd       => { enable => 'yes' },
    ROLE        => 'web',
    SITE        => 'dc2',
    PORTS       => [ 80, 443 ],
    ENABLED     => JSON::true()
);
$write_system->(
    'web-01',
    {
        %web01_vars,
        services => {
            state => {
                sshd    => 'enabled_started',
                nginx   => 'enabled',
                telnetd => 'disabled_stopped'
            },
            vars => {
                sshd  => { sshd_flags  => '-4', sshd_rsa_enable => 'NO' },
                nginx => { nginx_flags => '-q' }
            }
        }
    }
);
$dn->config->{cmdb_dir} = $cmdb_dir;
run_cmd( $root, 'cmdb.sync', {} );
is_deeply(
    {
        map { $_->{name} => [ $_->{kind}, $_->{status} ] } @{
            run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows}
        }
    },
    {
        sshd                   => [ 'service',     'ok' ],
        nginx                  => [ 'service',     'drift' ],
        telnetd                => [ 'service',     'ok' ],
        'sshd|sshd_flags'      => [ 'service_var', 'ok' ],
        'sshd|sshd_rsa_enable' => [ 'service_var', 'drift' ],
        'nginx|nginx_flags'    => [ 'service_var', 'unknown' ],
    },
    'cmdb.drift, with service vars'
);
is_deeply(
    [
        map { $_->{name} } @{
            run_cmd(
                $root, 'cmdb.drift',
                { instances => ['web-01'], drift_only => 1 }
            )->{rows}
        }
    ],
    [ 'nginx', 'nginx|nginx_flags', 'sshd|sshd_rsa_enable' ],
    'cmdb.drift drift_only'
);
# a section the last report skipped is unknown, not judged on old rows
{
    my $db = $dn->pg->db;
    my $web01_id = $schema->resultset('Instance')->find( { name => 'web-01' } )->id;
    my ( $old_skipped, $old_raw ) = @{ $db->query( 'SELECT skipped::text, raw::text FROM invarea_system WHERE instance_id = ?', $web01_id )->array };
    $db->query(
        q{UPDATE invarea_system SET skipped = '["services", "usb_devices"]',
            raw = coalesce(raw, '{}'::jsonb) || '{"errors":{"services":"service -e failed"}}' WHERE instance_id = ?},
        $web01_id
    );
    is_deeply(
        [
            map { join( ' | ', map { $_ // '-' } @{$_}{qw(kind name status why)} ) }
              grep { $_->{kind} =~ /\Aservice/ }
              @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} }
        ],
        ['service |  | unknown | the last inventory skipped services, service -e failed'],
        'cmdb.drift is unknown for a skipped section, with the agent\'s error'
    );
    is_deeply(
        run_cmd( $root, 'inventory.health', {} )->{rows},
        [ { section => 'services', error => 'service -e failed', count => 1, instances => ['www:web:web-01'] } ],
        'inventory.health lists the errors'
    );
    is_deeply(
        [
            map { $_->{section} . ' ' . ( $_->{error} // '-' ) }
              @{ run_cmd( $root, 'inventory.health', { skipped => 1, instances => ['web-01'] } )->{rows} }
        ],
        [ 'services service -e failed', 'usb_devices -' ],
        'and with skipped, those skipped without one'
    );
    is_deeply( run_cmd( $root, 'inventory.health', { groups => ['nope'] } )->{rows}, [], 'inventory.health takes the instance filter' );
    $db->query( 'UPDATE invarea_system SET skipped = ?::jsonb, raw = ?::jsonb WHERE instance_id = ?', $old_skipped, $old_raw, $web01_id );
}
# cabling and VLANs against what web-01 hears
{
    my $web01_id = $schema->resultset('Instance')->find( { name => 'web-01' } )->id;
    my $db       = $dn->pg->db;
    # the reports above skip the network sections, which would make its
    # network drift unknown
    my $old_skipped = $db->query( 'SELECT skipped::text FROM invarea_system WHERE instance_id = ?', $web01_id )->array->[0];
    $db->query( 'UPDATE invarea_system SET skipped = NULL WHERE instance_id = ?', $web01_id );
    $db->query(
        q{INSERT INTO invarea_network_neighbors (instance_id, key, interface, system_name, port_id, vlan_id, raw)
            VALUES (?, ?, ?, ?, ?, ?, ?::jsonb)}, $web01_id, 'eth0|x|Ethernet12', 'eth0', 'core-sw1.example.com',
        'Ethernet12', 30, '{"vlans":"30,100"}'
    );
    # an Intel NIC whose firmware LLDP agent eats the frames
    $db->query(
        q{INSERT INTO invarea_link_settings (instance_id, key, interface, "group", name, value)
            VALUES (?, ?, ?, ?, ?, ?)}, $web01_id, 'eth1|priv_flag|disable-fw-lldp', 'eth1', 'priv_flag',
        'disable-fw-lldp', 'off'
    );
    is_deeply( run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )->{firmware_lldp},
        ['eth1'], 'instance.show lists where the firmware LLDP agent leaves nothing heard' );
    my %services = (
        state => { sshd => 'enabled_started', nginx => 'enabled', telnetd => 'disabled_stopped' },
        vars  => { sshd => { sshd_flags => '-4', sshd_rsa_enable => 'NO' }, nginx => { nginx_flags => '-q' } }
    );
    $write_system->(
        'web-01',
        {
            %web01_vars,
            services => \%services,
            network  => { interfaces => { 'eth0.100' => { kind => 'vlan', parent => 'eth0', vlan_id => 100 } } },
            cabling  => { eth0 => { switch => 'core-sw1', port => 'Ethernet12', pvid => 20 }, eth1 => { pvid => 9999 } },
        }
    );
    my $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( [ map { $_->{error} } @{ $sync->{invalid_cabling} } ],
        ['pvid of eth1 is not a VLAN ID, 1 to 4094'], 'invalid cabling listed on sync' );
    $write_system->(
        'web-01',
        {
            %web01_vars,
            services => \%services,
            network  => { interfaces => { 'eth0.100' => { kind => 'vlan', parent => 'eth0', vlan_id => 100 } } },
            cabling  => {
                eth0 => { switch => 'core-sw1', port => 'Ethernet12', pvid => 20 },
                eth1 => { switch => 'core-sw1' }
            },
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    my %drift = map { $_->{kind} . ' ' . $_->{name} => $_->{status} . ' ' . ( $_->{why} // '' ) }
      grep { $_->{kind} =~ /\Anetwork_(?:vlan|cabling)\z/ }
      @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} };
    is_deeply(
        \%drift,
        {
            'network_vlan eth0.100 on eth0' => 'ok ',
            'network_cabling eth0'          => 'drift PVID 30 not 20',
            'network_cabling eth1'          => 'unknown no neighbor heard on eth1, its firmware LLDP agent is on',
        },
        'cmdb.drift, tagged VLANs and cabling from the neighbors, and why nothing is heard'
    );
    $db->query( 'DELETE FROM invarea_network_neighbors WHERE instance_id = ?', $web01_id );
    $db->query( 'DELETE FROM invarea_link_settings WHERE instance_id = ?',     $web01_id );
    $db->query( 'UPDATE invarea_system SET skipped = ?::jsonb WHERE instance_id = ?', $old_skipped, $web01_id );
    $write_system->( 'web-01', { %web01_vars, services => \%services } );
    run_cmd( $root, 'cmdb.sync', {} );
}
ok( !eval { run_cmd( $ops, 'cmdb.drift', {} ); 1 },
    'cmdb.drift needs its permissions' );

# capture, the services var web-01's inventory gives, which drift then
# finds as it is
{
    my $captured = run_cmd( $root, 'cmdb.capture', { instances => ['web-01'], areas => ['services'] } );
    is_deeply( $captured->{members}, ['www:web:web-01'], 'cmdb.capture of one instance' );
    is_deeply( [ keys( %{ $captured->{vars} } ) ], ['services'], 'only the areas asked for' );
    is( $captured->{vars}{services}{state}{sshd},
        'enabled_started', 'enabled with no default known is captured' );
    $write_system->( 'web-01', { %web01_vars, services => $captured->{vars}{services} } );
    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        [
            map { $_->{name} . ' ' . $_->{status} }
              grep { $_->{kind} =~ /\Aservice/ && $_->{status} ne 'ok' }
              @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} }
        ],
        [],
        'what capture gives drift finds as it is'
    );
    my $web01_id = $schema->resultset('Instance')->find( { name => 'web-01' } )->id;
    $dn->pg->db->query( q{UPDATE invarea_services SET default_enabled = true WHERE instance_id = ? AND name = 'sshd'},
        $web01_id );
    ok(
        !exists(
            run_cmd( $root, 'cmdb.capture', { instances => ['web-01'], areas => ['services'] } )
              ->{vars}{services}{state}{sshd}
        ),
        'a service at its default is left out'
    );
    ok( !eval { run_cmd( $root, 'cmdb.capture', { areas => ['nope'] } ); 1 }, 'cmdb.capture refuses an unknown area' );
    ok( !eval { run_cmd( $root, 'cmdb.capture', { instances => ['nope-*'] } ); 1 },
        'cmdb.capture refuses matching nothing' );
    my $common = run_cmd( $root, 'cmdb.capture', { areas => ['services'] } );
    ok( scalar( @{ $common->{members} } ) > 1, 'cmdb.capture of more than one instance' );
    is( ref( $common->{disagree} ), 'ARRAY', 'says what differs' );
    $write_system->( 'web-01', { %web01_vars, services =>  {
                state => { sshd => q{enabled_started}, nginx => q{enabled}, telnetd => q{disabled_stopped} },
                vars  => { sshd => { sshd_flags => q{-4}, sshd_rsa_enable => q{NO} }, nginx => { nginx_flags => q{-q} } }
            } } );
    run_cmd( $root, 'cmdb.sync', {} );
}

# managed files, synced from files_dir, rendered, and compared with the inventory
my $files_dir = "$dir/files_dir";
mkdir($_)
  or die $OS_ERROR
  foreach ( $files_dir, "$files_dir/files", "$files_dir/templates" );
open( my $motd_fh, '>', "$files_dir/files/motd" ) or die $OS_ERROR;
print $motd_fh "welcome\n";
close($motd_fh);
open( my $tt_fh, '>', "$files_dir/templates/site.tt" ) or die $OS_ERROR;
print $tt_fh "site [% SITE %] on [% dn.instance %]\n";
close($tt_fh);
ok( !eval { run_cmd( $root, 'files.sync', {} ); 1 },
    'files.sync needs files_dir' );
$dn->config->{files_dir} = $files_dir;
is_deeply(
    run_cmd( $root, 'files.sync', { dry_run => 1 } )->{added},
    [ 'files/motd', 'templates/site.tt' ],
    'files.sync dry run'
);
is( scalar( @{ run_cmd( $root, 'files.list', {} )->{rows} } ),
    0, 'dry run synced nothing' );
run_cmd( $root, 'files.sync', {} );
is_deeply(
    [ map { $_->{name} } @{ run_cmd( $root, 'files.list', {} )->{rows} } ],
    [ 'files/motd', 'templates/site.tt' ], 'files.list' );
is(
    MIME::Base64::decode_base64(
        run_cmd( $root, 'files.show', { name => 'files/motd' } )->{row}{content}
    ),
    "welcome\n",
    'files.show'
);
ok( !eval { run_cmd( $root, 'files.show', { name => 'motd' } ); 1 },
    'files.show needs the dir' );
ok( !eval { run_cmd( $ops, 'files.list', {} ); 1 },
    'files.list needs its permission' );
is(
    run_cmd(
        $root, 'files.render',
        { template => 'site.tt', name => 'www:web:web-01' }
    )->{content},
    "site dc2 on web-01\n",
    'files.render'
);
my %web01_files = (
    '/etc/motd' => { source   => 'motd', mode => '0644' },
    '/etc/site' => { template => 'site.tt' },
    '/etc/old'  => { state    => 'absent' },
);
$write_system->(
    'web-01',
    {
        %web01_vars,
        services => { state => { sshd => 'enabled_started' } },
        files    => \%web01_files
    }
);
run_cmd( $root, 'cmdb.sync', {} );
my $file_drift = sub {
    return {
        map  { $_->{name} => $_->{status} }
        grep { $_->{kind} eq 'file' } @{
            run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows}
        }
    };
};
is_deeply(
    $file_drift->(),
    {
        '/etc/motd' => 'unknown',
        '/etc/site' => 'unknown',
        '/etc/old'  => 'unknown'
    },
    'no managed files inventory is unknown'
);
$oslvm_push->(
    services      => [ { name => 'sshd', enabled => 1, running => 1 } ],
    managed_files => [
        {
            path        => '/etc/motd',
            sha256      => Digest::SHA::sha256_hex("welcome\n"),
            size        => 8,
            mode        => '0600',
            owner       => 'root',
            owner_group => 'wheel'
        },
        {
            path        => '/etc/site',
            sha256      => Digest::SHA::sha256_hex("site dc2 on web-01\n"),
            size        => 19,
            mode        => '0644',
            owner       => 'root',
            owner_group => 'wheel'
        },
    ],
)->json_is( '/changes/managed_files/added' => 2 );
is_deeply(
    $file_drift->(),
    { '/etc/motd' => 'drift', '/etc/site' => 'ok', '/etc/old' => 'ok' },
    'cmdb.drift files'
);
# the agent says its file_paths only cover /etc/motd
my @web01_managed = (
    {
        path        => '/etc/motd',
        sha256      => Digest::SHA::sha256_hex("welcome\n"),
        size        => 8,
        mode        => '0644',
        owner       => 'root',
        owner_group => 'wheel'
    },
);
$oslvm_push->(
    services       => [ { name => 'sshd', enabled => 1, running => 1 } ],
    managed_files  => \@web01_managed,
    agent_settings => [
        {
            signing_enforced => JSON::false(),
            file_paths       => ['/etc/motd'],
            inventory        => { skip => [ 'bmc', 'network.wireless' ], oslvms => ['packages'] }
        }
    ],
)->json_is( '/changes/agent_settings/added' => 1 );
is_deeply(
    $file_drift->(),
    { '/etc/motd' => 'ok', '/etc/site' => 'unknown', '/etc/old' => 'unknown' },
    'cmdb.drift, files outside the agent\'s file_paths unknown'
);
my $files_dry = run_cmd(
    $root,
    'job.create',
    {
        job_type         => 'files_deploy',
        instance_targets => ['web-01'],
        dry_run          => 1
    }
);
is_deeply(
    $files_dry->{outside_file_paths},
    [ { full_name => 'www:web:web-01', paths => [ '/etc/old', '/etc/site' ] } ],
    'job.create dry run says which files the agent would refuse'
);
is_deeply(
    run_cmd( $root, 'job.create',
        { job_type => 'shell', job_details => { run => 'uptime' }, instance_targets => ['web-01'], dry_run => 1 }
    )->{outside_file_paths},
    [],
    'not for jobs that deploy no files'
);
# why a section is unknown, from the agent's settings
my $collected = $daemon->_inventory_skipped( $web01->id );
is_deeply(
    $collected->{settings},
    { skip => [ 'bmc', 'network.wireless' ], oslvms => ['packages'] },
    'agent settings loaded'
);
is_deeply( $collected->{file_paths}, ['/etc/motd'],    'its file_paths' );
is(
    Monitoring::Sneck::DangerNoodle::Daemon::_skipped_drift_row(
        { %{$collected}, types => { bmc => 1, bmc_users => 1 } },
        'bmc_user', qw(bmc bmc_users)
    )->{why},
    'the last inventory skipped bmc, bmc_users, as bmc is in inventory_skip on the agent',
    'skipped as the agent leaves its area out, each section of it told by its path'
);
is(
    Monitoring::Sneck::DangerNoodle::Daemon::_skipped_drift_row(
        { %{$collected}, types => { wireless_stations => 1, oslvm_users => 1, oslvm_packages => 1, users => 1 } },
        'wifi', qw(wireless_stations oslvm_users oslvm_packages users)
    )->{why},
    'the last inventory skipped wireless_stations, oslvm_users, oslvm_packages, users, '
        . 'as network.wireless is in inventory_skip on the agent, as users.users is not in inventory_oslvms on the agent',
    'a part of a area left out, and what is not collected inside OSLVMs, but not what is, or was not left out'
);
is(
    Monitoring::Sneck::DangerNoodle::Daemon::_skipped_drift_row(
        { %{$collected}, types => { time => 1 }, errors => { time => 'no chronyc' } },
        'time_zone', 'time'
    )->{why},
    'the last inventory skipped time, no chronyc',
    'the agent\'s error, not a setting, when there is one'
);
is(
    Monitoring::Sneck::DangerNoodle::Daemon::_skipped_drift_row(
        { %{$collected}, types => { managed_files => 1 }, file_paths => [] },
        'file', 'managed_files'
    )->{why},
    'the last inventory skipped managed_files, as the agent has no file_paths',
    'no file_paths'
);
$web01_files{'/etc/site'} = { template => 'nope.tt' };
$write_system->( 'web-01', { %web01_vars, files => \%web01_files } );
run_cmd( $root, 'cmdb.sync', {} );
like(
    (
        grep { $_->{kind} eq 'file' } @{
            run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows}
        }
    )[0]->{why},
    qr/could not be built, .*nope.tt is not synced/,
    'files that can not be built shown as unknown'
);
$dn->config->{files_dir} = '';
$write_system->( 'web-01', \%web01_vars );
run_cmd( $root, 'cmdb.sync', {} );
$dn->config->{cmdb_dir} = '';

# holds, the host's and inside OSLVMs, sharing a table
$oslvm_push->(
    holds       => [ { name  => 'curl' }, { name => 'openssl' } ],
    oslvm_holds => [ { oslvm => 'jail/www', name => 'nginx' } ],
  )
  ->json_is( '/changes/holds/added'       => 2 )
  ->json_is( '/changes/oslvm_holds/added' => 1 );
$shown = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'holds' } );
is_deeply(
    [ sort( map { $_->{name} } @{ $shown->{holds} } ) ],
    [ 'curl', 'openssl' ],
    'host holds'
);
$oslvm_push->(
    holds               => [ { name => 'curl' } ],
    skipped_oslvm_holds => ['jail/www'],
  )
  ->json_is( '/changes/holds/removed'       => 1 )
  ->json_is( '/changes/oslvm_holds/removed' => 0 );

# repos, the host's and inside OSLVMs, sharing a table
$oslvm_push->(
    repos => [
        {
            name    => 'debian',
            url     => 'https://deb.debian.org/debian',
            enabled => 1,
            signed  => 1
        },
        {
            name        => 'local',
            url         => 'file:/srv/repo',
            enabled     => 1,
            signed      => 0,
            signing_key => undef,
            managed     => 1,
            raw         => { suites => './' }
        },
    ],
    oslvm_repos => [
        {
            oslvm  => 'jail/www',
            name   => 'FreeBSD',
            url    => 'pkg+https://pkg.FreeBSD.org/x',
            signed => 1
        }
    ],
  )
  ->json_is( '/changes/repos/added'       => 2 )
  ->json_is( '/changes/oslvm_repos/added' => 1 );
$shown = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'repos' } );
is_deeply(
    [ sort( map { $_->{name} } @{ $shown->{repos} } ) ],
    [ 'debian', 'local' ],
    'host repos'
);
is_deeply(
    [
        map { $_->{name} } @{
            run_cmd( $root, 'inventory.list',
                { type => 'repos', unsigned => 1 } )->{rows}
        }
    ],
    ['local'],
    'only unsigned repos'
);
is_deeply(
    [
        map { $_->{type} . ' ' . $_->{row}{name} } @{
            run_cmd( $root, 'inventory.find',
                { value => 'HTTPS://deb.debian.org/debian' } )->{rows}
        }
    ],
    ['repos debian'],
    'repo found by URL'
);
$oslvm_push->(
    repos => [
        {
            name    => 'debian',
            url     => 'https://deb.debian.org/debian',
            enabled => 0,
            signed  => 1
        }
    ],
    skipped_oslvm_repos => ['jail/www'],
  )
  ->json_is( '/changes/repos/removed'       => 1 )
  ->json_is( '/changes/repos/changed'       => 1 )
  ->json_is( '/changes/oslvm_repos/removed' => 0 );

# listening sockets, the host's and inside OSLVMs, sharing a table
$oslvm_push->(
    listening => [
        {
            protocol => 'tcp',
            address  => '*',
            port     => 22,
            commands => 'sshd',
            users    => 'root'
        },
        {
            protocol => 'tcp',
            address  => '0.0.0.0',
            port     => 80,
            commands => 'nginx',
            users    => 'root,www'
        },
    ],
    oslvm_listening => [
        {
            oslvm    => 'jail/www',
            protocol => 'tcp',
            address  => '192.0.2.80',
            port     => 80
        }
    ],
  )
  ->json_is( '/changes/listening/added'       => 2 )
  ->json_is( '/changes/oslvm_listening/added' => 1 );
$shown = run_cmd( $root, 'inventory.show',
    { name => 'www:web:web-01', type => 'listening' } );
is_deeply(
    [ sort( map { $_->{port} } @{ $shown->{listening} } ) ],
    [ 22, 80 ],
    'host listening'
);

# --where filters on inventory.list
my $where_ports = sub {
    my ( $type, @where ) = @_;
    return [
        sort { $a <=> $b }
        map { $_->{port} } @{
            run_cmd( $root, 'inventory.list',
                { type => $type, instances => ['web-01'], where => \@where } )->{rows}
        }
    ];
};
is_deeply( $where_ports->( 'listening', 'port=22' ),             [22],      'where, number' );
is_deeply( $where_ports->( 'listening', 'port>=23' ),            [80],      'where, number compared' );
is_deeply( $where_ports->( 'listening', 'commands=NGINX' ),      [80],      'where, plain ignoring case' );
is_deeply( $where_ports->( 'listening', 'users=/(^|,)www/' ),    [80],      'where, regex' );
is_deeply( $where_ports->( 'listening', 'address=0.0.*' ),       [80],      'where, glob' );
is_deeply( $where_ports->( 'listening', 'commands!=sshd' ),      [80],      'where, !=' );
is_deeply( $where_ports->( 'listening', 'protocol=tcp', 'port<80' ), [22],  'where, several ANDed' );
is_deeply( $where_ports->( 'oslvm_listening', 'commands=' ),     [80],      'where, empty matches unset' );
is_deeply( $where_ports->( 'oslvm_listening', 'commands!=sshd' ), [80],     'where, != includes unset' );
is_deeply( $where_ports->( 'oslvm_listening', 'commands!!=sshd' ), [],      'where, !!= excludes unset' );
is_deeply( $where_ports->( 'oslvm_listening', 'oslvm=jail/*' ),  [80],      'where, oslvm' );
is_deeply( $where_ports->( 'listening', 'last_seen>=2000-01-01' ), [ 22, 80 ], 'where, time' );
ok( !eval { run_cmd( $root, 'inventory.list', { type => 'listening', where => ['nope=1'] } ); 1 },
    'where, unknown field refused' );
like( $EVAL_ERROR, qr/where field "nope" is not one of listening's, which are/, 'saying which fields there are' );
ok( !eval { run_cmd( $root, 'inventory.list', { type => 'listening', where => ['commands=/(/'] } ); 1 },
    'where, bad regex refused' );
like( $EVAL_ERROR, qr/where not usable, invalid regular expression/, 'saying so' );
is_deeply( $where_ports->( 'listening', 'port=22' ), [22], 'still usable after a bad regex' );

# --iwhere on the instance filter
my $iwhere_names = sub {
    my ( $command, @iwhere ) = @_;
    my $result = run_cmd( $root, $command, { iwhere => \@iwhere, type => 'listening' } );
    my %names = map { $_->{full_name} => 1 } @{ $result->{rows} };
    return [ sort( keys(%names) ) ];
};
is_deeply( $iwhere_names->( 'instance.list', 'listening=port=80' ), ['www:web:web-01'], 'iwhere, instance list' );
is_deeply( $iwhere_names->( 'instance.list', 'listening=port=80', 'listening=commands=nginx' ),
    ['www:web:web-01'], 'iwhere, one row passing both' );
is_deeply( $iwhere_names->( 'instance.list', 'listening=port=22', 'listening=commands=nginx' ),
    [], 'iwhere, not split over rows' );
ok( !grep( { $_ eq 'www:web:web-01' } @{ $iwhere_names->( 'instance.list', '!listening=port=80' ) } ),
    'iwhere, ! leaves it out' );
ok( scalar( @{ $iwhere_names->( 'instance.list', '!listening=port=80' ) } ) > 0,
    'iwhere, ! keeps the rest, those without inventory included' );
is_deeply( $iwhere_names->( 'instance.list', 'system=os=freebsd' ), [], 'iwhere, system' );
is_deeply( $iwhere_names->( 'inventory.list', 'listening=port=80' ), ['www:web:web-01'], 'iwhere, inventory list' );
ok( !eval { run_cmd( $root, 'instance.list', { iwhere => ['nope=port=80'] } ); 1 }, 'iwhere, bad type refused' );
like( $EVAL_ERROR, qr/unknown inventory type "nope"/, 'saying so' );
ok( !eval { run_cmd( $root, 'instance.list', { iwhere => ['listening=nope=1'] } ); 1 }, 'iwhere, bad field refused' );

# --iwhere as job, template, and cron targets
{
    my $job_names = sub {
        my ($job) = @_;
        return [ sort( map { $_->{full_name} } @{ $job->{tasks} } ) ];
    };
    my $iw_job = run_cmd( $root, 'job.create',
        { job_type => 'shell', job_details => { run => 'uptime' }, inventory_targets => ['listening=port=80'] } );
    is_deeply( $job_names->($iw_job), ['www:web:web-01'], 'job, inventory target alone' );
    is_deeply( run_cmd( $root, 'job.show', { id => $iw_job->{row}{id} } )->{row}{inventory_targets},
        ['listening=port=80'], 'job, inventory targets kept' );
    my $not_job = run_cmd(
        $root,
        'job.create',
        {
            job_type          => 'shell',
            job_details       => { run => 'uptime' },
            instance_targets  => ['web-0*'],
            inventory_targets => ['!listening=port=80'],
        }
    );
    ok( !grep( { $_ eq 'www:web:web-01' } @{ $job_names->($not_job) } ), 'job, ! inventory target' );
    ok( !eval {
            run_cmd( $root, 'job.create',
                { job_type => 'shell', job_details => { run => 'x' }, inventory_targets => ['listening=nope=1'] } );
            1;
        },
        'job, bad inventory target refused'
    );
    like( $EVAL_ERROR, qr/where field "nope" is not one of listening's/, 'saying why' );

    run_cmd( $root, 'template.create',
        { name => 'iw-uptime', job_type => 'shell', job_details => { run => 'uptime' }, inventory_targets => ['listening=port=80'] } );
    is_deeply( $job_names->( run_cmd( $root, 'job.create', { template => 'iw-uptime' } ) ),
        ['www:web:web-01'], 'template, inventory targets used' );

    run_cmd( $root, 'cron.create',
        { name => 'iw-cron', schedule => '0 3 * * *', template => 'iw-uptime' } );
    is_deeply( run_cmd( $root, 'cron.show', { name => 'iw-cron' } )->{targets},
        ['www:web:web-01'], 'cron, inventory targets from its template' );
    ok( !eval { run_cmd( $root, 'cron.payload', { name => 'iw-cron' } ); 1 }, 'cron, can not be signed' );
    like( $EVAL_ERROR, qr/inventory targets can not be checked by agents/, 'saying why' );
    run_cmd( $root, 'cron.delete',     { name => 'iw-cron' } );
    run_cmd( $root, 'template.delete', { name => 'iw-uptime' } );
}
$oslvm_push->(
    listening => [
        {
            protocol => 'tcp',
            address  => '*',
            port     => 22,
            commands => 'sshd',
            users    => 'root'
        }
    ],
    skipped_oslvm_listening => ['jail/www'],
  )
  ->json_is( '/changes/listening/removed'       => 1 )
  ->json_is( '/changes/oslvm_listening/removed' => 0 );

# findings in container images
my $image_push = sub {
    my (%sections) = @_;
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    return $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [
                ( grep { $_ ne 'oslvms' } @hardware ), 'packages',
                'vulnerabilities'
            ],
            %sections
        }
    )->status_is(200);
}; ## end $image_push = sub
$image_push->(
    oslvms => [
        { name => 'cache', kind => 'docker', image => 'redis:7', running => 0 }
    ],
    oslvm_packages => [
        {
            oslvm   => 'docker/cache',
            name    => 'libssl3',
            version => '3.0.15-1~deb12u1',
            manager => 'debian'
        },
        {
            oslvm   => 'jail/www',
            name    => 'nginx',
            version => '1.26.1',
            manager => 'pkg'
        },
    ],
    oslvm_vulnerabilities => [
        {
            oslvm         => 'docker/cache',
            package       => 'libssl3',
            version       => '3.0.15-1~deb12u1',
            vuln_id       => 'CVE-2026-3001',
            cves          => 'CVE-2026-3001',
            fixed_version => '3.0.15-1~deb12u2',
            source        => 'trivy image'
        },
        {
            oslvm         => 'jail/www',
            package       => 'nginx',
            version       => '1.26.1',
            vuln_id       => 'CVE-2026-3002',
            cves          => 'CVE-2026-3002',
            fixed_version => '1.26.2',
        },
    ],
)->json_is( '/changes/oslvm_vulnerabilities/added' => 2 );
my $image_rows =
  run_cmd( $root, 'vuln.list', { images => ['redis:*'] } )->{rows};
is_deeply(
    [ map { join( ' ', @{$_}{qw(oslvm image vuln_id)} ) } @{$image_rows} ],
    ['docker/cache redis:7 CVE-2026-3001'],
    'vuln.list by image'
);
is(
    scalar(
        @{ run_cmd( $root, 'vuln.list', { images => ['nginx:*'] } )->{rows} }
    ),
    0,
    'other image'
);
is(
    run_cmd( $root, 'package.list', { oslvms => ['docker/*'] } )
      ->{rows}[0]{image},
    'redis:7',
    'package.list image'
);
my $image_fix = eval {
    run_cmd( $root, 'vuln.fix', { cves => ['CVE-2026-3001'], dry_run => 1 } );
};
ok( !defined($image_fix), 'nothing to fix in a image' );
my $image_fix_skips = run_cmd( $root, 'vuln.fix',
    { cves => [ 'CVE-2026-3001', 'CVE-2026-3002' ], dry_run => 1 } )->{skipped};
my ($image_skip) =
  grep { ( $_->{oslvm} // '' ) eq 'docker/cache' } @{$image_fix_skips};
like(
    $image_skip->{why},
    qr/rebuild the image redis:7/,
    'vuln.fix says which image to rebuild'
);
my $by_image = run_cmd(
    $root,
    'vuln_exception.create',
    {
        cves        => ['CVE-2026-3001'],
        images      => ['redis:*'],
        description => 'rebuild planned',
        until       => '2099-01-01'
    }
);
is(
    run_cmd( $root, 'vuln.list', { cves => ['CVE-2026-3001'] } )
      ->{rows}[0]{exception_id},
    $by_image->{row}{id},
    'exception scoped to a image'
);
is(
    run_cmd( $root, 'vuln_exception.show', { id => $by_image->{row}{id} } )
      ->{covering}[0]{image},
    'redis:7',
    'exception covering shows the image'
);
run_cmd( $root, 'vuln_exception.delete', { id => $by_image->{row}{id} } );
$image_push->(
    oslvms                => [],
    oslvm_packages        => [],
    oslvm_vulnerabilities => []
)->json_is( '/changes/oslvm_vulnerabilities/removed' => 2 );

# signed jobs
SKIP: {
    skip( 'ssh-keygen not found', 169 )
      if !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' );
    foreach my $key_name (qw(signer second stranger)) {
        system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', $key_name,
            '-f', "$dir/$key_name" ) == 0
          or die('ssh-keygen failed');
    }
    my $sign = sub {
        return Crypt::JSON::Sign->new( payload_json => $_[0], namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE )->sign("$dir/$_[1]");
    };
    my %shell_job = (
        job_type         => 'shell',
        job_details      => { run => 'uptime' },
        instance_targets => ['web-01']
    );

    $dn->config->{required_signatures} = 1;
    my $held = run_cmd( $root, 'job.create', \%shell_job );
    is( $held->{row}{awaiting_signatures}, 1, 'held for signatures' );
    my $payload = JSON->new->decode( $held->{row}{signed_payload} );
    is( $payload->{job_id}, $held->{row}{id}, 'payload has the job ID' );
    is_deeply( $payload->{targets}, ['www:web:web-01'], 'payload targets' );
    is_deeply( $payload->{job_details}, { run => 'uptime' },
        'payload details' );
    is( $payload->{not_after} - $payload->{not_before},
        86400, 'default window' );
    unlike( $held->{row}{signed_payload}, qr/[^\x00-\x7f]/,
        'payload is ASCII' );
    my $stored =
      $schema->resultset('Job')->find( $held->{row}{id} )->signed_payload;
    like( $stored, qr/\Av1:/, 'payload encrypted at rest' );
    unlike( $stored, qr/uptime/, 'payload not readable at rest' );
    ok(
        !grep( { exists( $_->{new}{signed_payload} ) } @{
                run_cmd( $root, 'job.history', { id => $held->{row}{id} } )
                  ->{rows}
        } ),
        'history leaves the payload out'
    );
    my $ops_list = run_cmd( $root, 'acl.create',
        { permission => 'job.list', nss_users => ['jdoe'] } );
    # jdoe may use secrets on web-01, which shows it too, so someone who
    # may only list jobs.
    my $lister =
      FakeCtx->new( user => 'asmith', uid => 1002, groups => ['asmith'] );
    my $lister_acl = run_cmd( $root, 'acl.create',
        { permission => 'job.list', nss_users => ['asmith'] } );
    is(
        run_cmd( $lister, 'job.show', { id => $held->{row}{id} } )
          ->{row}{signed_payload},
        undef,
        'payload hidden without job.sign or secret.use'
    );
    run_cmd( $root, 'acl.delete', { id => $lister_acl->{row}{id} } );
    my $polled =
      $t->post_ok( '/api/v1/poll' => \%auth_new => json => {} )
      ->status_is(200)
      ->tx->res->json;
    ok( !grep( { $_->{job_id} == $held->{row}{id} } @{ $polled->{tasks} } ),
        'held tasks not handed out' );
    $t->post_ok( "/api/v1/task/$held->{tasks}[0]{id}/pickup" => \%auth_new )
      ->status_is(409);
    is_deeply(
        [
            map { $_->{id} } @{
                run_cmd( $root, 'job.list', { awaiting_signatures => 1 } )
                  ->{rows}
            }
        ],
        [ $held->{row}{id} ],
        'job.list awaiting_signatures'
    );

    ok(
        !eval {
            run_cmd( $root, 'job.sign',
                { id => $held->{row}{id}, signature => 'junk' } );
            1;
        },
        'junk refused'
    );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.sign',
                {
                    id        => $held->{row}{id},
                    signature =>
                      $sign->( $held->{row}{signed_payload} . ' ', 'signer' )
                }
            );
            1;
        },
        'signature over something else refused'
    );
    my $good = $sign->( $held->{row}{signed_payload}, 'signer' );
    ok(
        !eval {
            run_cmd( $ops, 'job.sign',
                { id => $held->{row}{id}, signature => $good } );
            1;
        },
        'job.sign permission needed'
    );
    my $signed = run_cmd( $root, 'job.sign',
        { id => $held->{row}{id}, signature => $good } );
    is( $signed->{signers},                  1, 'one signer' );
    is( $signed->{released},                 1, 'released once signed' );
    is( $signed->{row}{awaiting_signatures}, 0, 'no longer waiting' );
    my $picked =
      $t->post_ok( "/api/v1/task/$held->{tasks}[0]{id}/pickup" => \%auth_new )
      ->status_is(200)
      ->tx->res->json;
    is(
        $picked->{signed}{payload},
        $held->{row}{signed_payload},
        'payload handed out as is'
    );
    is( $picked->{signed}{signatures}[0],
        $good, 'signature handed out' );
    $t->post_ok(
        "/api/v1/task/$held->{tasks}[0]{id}/finish" => \%auth_new => form =>
          { state => 'ok', exit => 0 } )->status_is(200);

    # a two person rule, checked against allowed_signers
    open( my $allowed, '>', "$dir/allowed_signers" ) or die $OS_ERROR;
    foreach my $pair ( [ 'root', 'signer' ], [ 'jdoe', 'second' ] ) {
        open( my $pub, '<', "$dir/$pair->[1].pub" ) or die $OS_ERROR;
        print $allowed $pair->[0] . ' ' . <$pub>;
        close($pub);
    }
    close($allowed);
    $dn->config->{required_signatures} = 2;
    $dn->config->{allowed_signers}     = "$dir/allowed_signers";
    run_cmd( $root, 'acl.create',
        { permission => 'job.sign', nss_users => ['jdoe'] } );
    my $two = run_cmd( $root, 'job.create', \%shell_job );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.sign',
                {
                    id        => $two->{row}{id},
                    signature =>
                      $sign->( $two->{row}{signed_payload}, 'stranger' )
                }
            );
            1;
        },
        'key not in allowed_signers refused'
    );
    like( $EVAL_ERROR, qr/not in allowed_signers/, 'says why' );
    $signed = run_cmd(
        $root,
        'job.sign',
        {
            id        => $two->{row}{id},
            signature => $sign->( $two->{row}{signed_payload}, 'signer' )
        }
    );
    is( $signed->{signers} . '/' . $signed->{released},
        '1/0', 'one of two, still held' );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.sign',
                {
                    id        => $two->{row}{id},
                    signature =>
                      $sign->( $two->{row}{signed_payload}, 'second' )
                }
            );
            1;
        },
        'same user can not sign twice'
    );
    ok(
        !eval {
            run_cmd(
                $ops,
                'job.sign',
                {
                    id        => $two->{row}{id},
                    signature =>
                      $sign->( $two->{row}{signed_payload}, 'signer' )
                }
            );
            1;
        },
        'same key can not sign twice'
    );
    $signed = run_cmd(
        $ops,
        'job.sign',
        {
            id        => $two->{row}{id},
            signature => $sign->( $two->{row}{signed_payload}, 'second' )
        }
    );
    is( $signed->{signers} . '/' . $signed->{released},
        '2/1', 'second signer releases it' );
    my $shown = run_cmd( $root, 'job.show', { id => $two->{row}{id} } );
    is_deeply(
        [ map { @{ $_->{principals} } } @{ $shown->{row}{signing} } ],
        [ 'root', 'jdoe' ],
        'principals kept'
    );
    is( $shown->{row}{signing}[1]{signed_by}, 'nss:jdoe', 'who signed kept' );
    is( $shown->{row}{signers},               2,          'job.show signers' );
    is( $shown->{tasks}[0]{state}, 'pending', 'released task pending' );
    is(
        run_cmd( $ops, 'job.show', { id => $two->{row}{id} } )
          ->{row}{signed_payload},
        $two->{row}{signed_payload},
        'payload shown with job.sign'
    );
    run_cmd( $root, 'acl.delete', { id => $ops_list->{row}{id} } );
    run_cmd( $root, 'job.cancel', { id => $two->{row}{id} } );

    # secret values pinned, checked at pickup
    $dn->config->{required_signatures} = 1;
    run_cmd(
        $root,
        'secret.create',
        {
            name         => 'signed_pass',
            value_base64 => $b64->('first'),
            instances    => ['web-01']
        }
    );
    my %secret_signed = (
        %shell_job,
        job_details => { run => 'x', secret_env => { PASS => 'signed_pass' } }
    );
    my $sign_job = sub {
        my ($job) = @_;
        run_cmd(
            $root,
            'job.sign',
            {
                id        => $job->{row}{id},
                signature => $sign->( $job->{row}{signed_payload}, 'signer' )
            }
        );
    };
    my $pinned  = run_cmd( $root, 'job.create', \%secret_signed );
    my $decoded = JSON->new->decode( $pinned->{row}{signed_payload} );
    is(
        $decoded->{server_data}{'www:web:web-01'}{env}{PASS},
        Monitoring::Sneck::DangerNoodle::Signing::value_hash(
            $decoded->{salt}, 'env', 'PASS', 'first'
        ),
        'secret value pinned'
    );
    unlike( $pinned->{row}{signed_payload},
        qr/first/, 'value itself not in the payload' );
    $sign_job->($pinned);
    run_cmd( $root, 'secret.edit',
        { name => 'signed_pass', value_base64 => $b64->('second') } );
    $t->post_ok( "/api/v1/task/$pinned->{tasks}[0]{id}/pickup" => \%auth_new )
      ->status_is(409)
      ->json_like( '/error' => qr/env PASS changed/ );
    my $errored =
      run_cmd( $root, 'job.show', { id => $pinned->{row}{id} } )->{tasks}[0];
    is( $errored->{state}, 'errored', 'changed secret errors the task' );
    like(
        MIME::Base64::decode_base64(
            run_cmd(
                $root, 'task.output',
                { id => $errored->{id}, stream => 'stderr' }
            )->{data}
        ),
        qr/changed since the job was signed, env PASS changed/,
        'task output says why'
    );
    my $unchanged = run_cmd( $root, 'job.create', \%secret_signed );
    $sign_job->($unchanged);
    $t->post_ok(
        "/api/v1/task/$unchanged->{tasks}[0]{id}/pickup" => \%auth_new )
      ->status_is(200)
      ->json_is( '/job_details/env/PASS' => 'second' );
    $t->post_ok(
        "/api/v1/task/$unchanged->{tasks}[0]{id}/finish" => \%auth_new =>
          form => { state => 'ok', exit => 0 } )->status_is(200);
    run_cmd( $root, 'secret.delete', { name => 'signed_pass' } );
    $dn->config->{required_signatures} = 2;

    # windows, unsigned types, dry runs, and reruns
    my $late =
      run_cmd( $root, 'job.create', { %shell_job, expire => '2000-01-01' } );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.sign',
                {
                    id        => $late->{row}{id},
                    signature =>
                      $sign->( $late->{row}{signed_payload}, 'signer' )
                }
            );
            1;
        },
        'window ended'
    );
    like( $EVAL_ERROR, qr/window/, 'says the window ended' );
    $jobs->sweep;
    is(
        run_cmd( $root, 'job.show', { id => $late->{row}{id} } )
          ->{tasks}[0]{state},
        'pickup_timed_out',
        'unsigned past its window times out'
    );
    is(
        run_cmd( $root, 'job.create',
            { job_type => 'inventory', instance_targets => ['web-01'] } )
          ->{row}{awaiting_signatures},
        0,
        'unsigned job types not held'
    );
    is(
        run_cmd( $root, 'job.create', { %shell_job, dry_run => 1 } )
          ->{signatures_required},
        2,
        'dry run says how many are needed'
    );
    my $rerun = run_cmd( $root, 'job.rerun', { id => $two->{row}{id} } );
    is( $rerun->{row}{awaiting_signatures}, 1, 'reruns need signing again' );
    isnt(
        $rerun->{row}{signed_payload},
        $two->{row}{signed_payload},
        'rerun has its own payload'
    );

    $dn->config->{required_signatures} = 0;
    $dn->config->{allowed_signers}     = '';
    run_cmd( $root, 'job.cancel', { id => $_ } )
      foreach ( $two->{row}{id}, $late->{row}{id}, $rerun->{row}{id} );
    is(
        run_cmd( $root, 'job.create', \%shell_job )->{row}{awaiting_signatures},
        0,
        'not held by default'
    );

    # the key table
    $daemon->{keys} = Monitoring::Sneck::DangerNoodle::Keys->new(
        schema => $schema,
        config => $dn->config
    );
    my $key_signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::KEY_NAMESPACE );
    my $add_key = sub {
        my ( $ctx, $key_name, %opts ) = @_;
        open( my $pub, '<', "$dir/$key_name.pub" ) or die $OS_ERROR;
        my $challenge = run_cmd( $ctx, 'key.challenge',
            { action => 'add', public_key => scalar(<$pub>) } );
        close($pub);
        return run_cmd(
            $ctx,
            'key.add',
            {
                challenge_id => $challenge->{id},
                signature => $key_signer->sign_string(
                    $challenge->{challenge}, "$dir/$key_name"
                ),
                %opts
            }
        );
    }; ## end $add_key = sub
    my $root_key = $add_key->( $root, 'signer' );
    is( $root_key->{row}{user_name}, 'root', 'key added' );
    my $jdoe_key =
      $add_key->( $ops, 'second', valid_before => '2999-01-01 00:00:00+00' );
    ok( !eval { $add_key->( $ops, 'signer' ); 1 },
        'someone else\'s key refused' );
    ok(
        !eval { $add_key->( $ops, 'second', valid_before => '2000-01-01' ); 1 },
        'adding it twice refused'
    );
    is_deeply(
        [
            map { $_->{user_name} } @{ run_cmd( $ops, 'key.list', {} )->{rows} }
        ],
        ['jdoe'],
        'own keys listed'
    );
    ok( !eval { run_cmd( $ops, 'key.list', { all => 1 } ); 1 },
        'everyone\'s keys need key.list' );
    is( scalar( @{ run_cmd( $root, 'key.list', { all => 1 } )->{rows} } ),
        2, 'all keys' );
    ok( !eval { run_cmd( $ops, 'key.export', {} ); 1 },
        'export needs key.list' );
    my $exported = run_cmd( $root, 'key.export', {} )->{allowed_signers};
    like(
        $exported,
qr/^jdoe valid-before="29990101000000Z" ssh-ed25519 \S+$/m,
        'export with valid-before'
    );
    like( $exported, qr/^root ssh-ed25519 \S+$/m,
        'export' );

    # signing_keys = table, with the export as allowed_signers too
    open( my $export_fh, '>', "$dir/exported_signers" ) or die $OS_ERROR;
    print $export_fh $exported;
    close($export_fh);
    $dn->config->{signing_keys}        = 'table';
    $dn->config->{required_signatures} = 1;
    my $table_job = run_cmd( $root, 'job.create', \%shell_job );
    my $sign_with = sub {
        my ($key_name) = @_;
        return run_cmd(
            $root,
            'job.sign',
            {
                id        => $table_job->{row}{id},
                signature =>
                  $sign->( $table_job->{row}{signed_payload}, $key_name )
            }
        );
    };
    ok( !eval { $sign_with->('second'); 1 }, 'another user\'s key refused' );
    like( $EVAL_ERROR, qr/not one of your keys/, 'says why' );
    ok( !eval { $sign_with->('stranger'); 1 }, 'key not in the table refused' );
    my $table_signed = $sign_with->('signer');
    is( $table_signed->{released}, 1, 'own key in the table counts' );
    is_deeply(
        run_cmd( $root, 'job.show', { id => $table_job->{row}{id} } )
          ->{row}{signing}[0]{principals},
        ['root'],
        'user name as principal'
    );
    $dn->config->{allowed_signers} = "$dir/exported_signers";
    my $both = run_cmd( $root, 'job.create', \%shell_job );
    is(
        run_cmd(
            $root,
            'job.sign',
            {
                id        => $both->{row}{id},
                signature => $sign->( $both->{row}{signed_payload}, 'signer' )
            }
        )->{released},
        1,
        'table and exported allowed_signers together'
    );
    run_cmd( $root, 'job.cancel', { id => $_ } )
      foreach ( $table_job->{row}{id}, $both->{row}{id} );
    $dn->config->{allowed_signers}     = '';
    $dn->config->{signing_keys}        = 'any';
    $dn->config->{required_signatures} = 0;

    # keyrings
    my %ring_job =
      ( job_type => 'keyring_update', instance_targets => ['web-01'] );
    my $ring      = run_cmd( $root, 'job.create', \%ring_job );
    my $ring_keys = $ring->{row}{job_details}{keys};
    is_deeply(
        [ map { $_->{user} } @{$ring_keys} ],
        [ 'jdoe', 'root' ],
        'keyring has the current keys'
    );
    is( $ring_keys->[0]{valid_before},
        '2999-01-01T00:00:00Z', 'valid_before in UTC' );
    is( $ring_keys->[1]{valid_before}, undef, 'no valid_before' );
    is( $ring->{row}{job_details}{not_after},
        undef, 'never runs out by default' );
    is_deeply(
        JSON->new->decode( $ring->{row}{signed_payload} )->{job_details}{keys},
        $ring_keys,
        'the keys are signed'
    );
    my $root_ring = run_cmd( $root, 'job.create',
        { %ring_job, job_details => { users => ['root'] } } );
    is_deeply( [ map { $_->{user} } @{ $root_ring->{row}{job_details}{keys} } ],
        ['root'], 'limited to users' );
    ok(
        !eval {
            run_cmd( $root, 'job.create',
                { %ring_job, job_details => { keys => [] } } );
            1;
        },
        'keys can not be given'
    );
    my $first_diff =
      run_cmd( $root, 'job.keyring_diff', { id => $ring->{row}{id} } );
    is( $first_diff->{previous},             undef, 'first keyring' );
    is( scalar( @{ $first_diff->{added} } ), 2,     'every key added' );

    $t->post_ok( "/api/v1/task/$ring->{tasks}[0]{id}/pickup" => \%auth_new )
      ->status_is(200)
      ->json_is( '/job_type'                => 'keyring_update' )
      ->json_is( '/job_details/keys/1/user' => 'root' );
    $t->post_ok(
        "/api/v1/task/$ring->{tasks}[0]{id}/finish" => \%auth_new => form =>
          { state => 'ok', exit => 0 } )->status_is(200);
    $t->post_ok( '/api/v1/poll' => \%auth_new => json =>
          { keyring => { job_id => $ring->{row}{id}, not_after => undef } } )
      ->status_is(200);
    is(
        run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )
          ->{row}{keyring_job_id},
        $ring->{row}{id},
        'installed keyring stored from poll'
    );
    my $ring_counts = run_cmd( $root, 'extend', {} )->{keyring};
    is( $ring_counts->{newest},  $ring->{row}{id}, 'extend newest keyring' );
    is( $ring_counts->{current}, 1,                'extend current' );
    ok( $ring_counts->{behind} >= 1, 'extend behind' );
    is( $ring_counts->{expired}, 0, 'extend expired' );

    $dn->config->{keyring_lifetime} = 3600;
    my $rerun_ring = run_cmd( $root, 'job.rerun', { id => $ring->{row}{id} } );
    ok( defined( $rerun_ring->{row}{job_details}{not_after} ),
        'rerun fills the keyring in again' );
    is_deeply(
        run_cmd( $root, 'job.keyring_diff', { id => $rerun_ring->{row}{id} } ),
        {
            previous => $ring->{row}{id},
            added    => [],
            removed  => [],
            changed  => []
        },
        'diff against the installed keyring'
    );
    $dn->config->{keyring_lifetime} = 0;
    $t->post_ok( '/api/v1/poll' => \%auth_new => json => { keyring => undef } )
      ->status_is(200);
    is(
        run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )
          ->{row}{keyring_job_id},
        undef,
        'no keyring cleared from poll'
    );
    run_cmd( $root, 'job.cancel', { id => $_ } )
      foreach ( $root_ring->{row}{id}, $rerun_ring->{row}{id} );

    # signed crons
    $dn->config->{required_signatures} = 1;
    run_cmd(
        $root,
        'secret.create',
        {
            name         => 'cron_pass',
            value_base64 => $b64->('one'),
            instances    => ['web-01']
        }
    );
    my %often = (
        name             => 'often',
        schedule         => '*/15 * * * *',
        job_type         => 'shell',
        job_details      => { run => 'x' },
        instance_targets => ['web-01']
    );
    ok(
        !eval { run_cmd( $root, 'cron.create', \%often ); 1 },
        'schedule more often than min_interval refused'
    );
    like( $EVAL_ERROR, qr/more often than min_interval/, 'says why' );
    is(
        run_cmd( $root, 'cron.create', { %often, min_interval => 600 } )
          ->{row}{min_interval},
        600,
        'a shorter min_interval allows it'
    );
    run_cmd(
        $root,
        'cron.create',
        {
            name        => 'signed-nightly',
            schedule    => '0 2 * * *',
            job_type    => 'shell',
            job_details =>
              { run => 'uptime', secret_env => { PASS => 'cron_pass' } },
            instance_targets => ['web-01'],
        }
    );
    my $cron_payload =
      run_cmd( $root, 'cron.payload', { name => 'signed-nightly' } );
    my $cron_decoded = JSON->new->decode( $cron_payload->{payload} );
    is( $cron_decoded->{kind},         'cron', 'cron payload' );
    is( $cron_decoded->{min_interval}, 3600,   'default min_interval signed' );
    is(
        $cron_decoded->{secrets}{env}{PASS},
        Monitoring::Sneck::DangerNoodle::Signing::value_hash(
            $cron_decoded->{salt}, 'env', 'PASS', 'one'
        ),
        'secret pinned'
    );
    is( $cron_payload->{state}, 'unsigned', 'not signed yet' );
    is_deeply( $cron_payload->{targets}, ['www:web:web-01'], 'targets now' );

    foreach my $refused (
        [ { group_targets => ['web'] },                    qr/primary only/ ],
        [ { group_targets => ['web'], needs_reboot => 1 }, qr/needs_reboot/ ],
        [
            { group_targets => ['web'], var_targets => { ROLE => ['web'] } },
            qr/CMDB var targets/
        ],
        [
            {
                job_type                   => 'keyring_update',
                job_details                => {},
                group_targets              => ['web'],
                group_targets_primary_only => 1
            },
            qr/keyring_update/
        ],
      )
    {
        run_cmd(
            $root,
            'cron.create',
            {
                name        => 'unsignable',
                schedule    => '0 3 * * *',
                job_type    => 'shell',
                job_details => { run => 'x' },
                %{ $refused->[0] }
            }
        );
        ok(
            !eval {
                run_cmd( $root, 'cron.payload', { name => 'unsignable' } );
                1;
            },
            'can not sign ' . $refused->[1]
        );
        like( $EVAL_ERROR, $refused->[1], 'says why for ' . $refused->[1] );
        run_cmd( $root, 'cron.delete', { name => 'unsignable' } );
    } ## end foreach my $refused ( [ { group_targets => ['web'...]}])

    ok(
        !eval {
            run_cmd(
                $root,
                'cron.sign',
                {
                    name      => 'signed-nightly',
                    payload   => $cron_payload->{payload},
                    signature => 'junk'
                }
            );
            1;
        },
        'junk signature refused'
    );
    my $cron_signed = run_cmd(
        $root,
        'cron.sign',
        {
            name      => 'signed-nightly',
            payload   => $cron_payload->{payload},
            signature => $sign->( $cron_payload->{payload}, 'signer' )
        }
    );
    is( $cron_signed->{state}, 'valid', 'signed' );
    is(
        run_cmd( $root, 'cron.show', { name => 'signed-nightly' } )
          ->{signature}{state},
        'valid',
        'cron.show signature'
    );
    is(
        (
            grep { $_->{name} eq 'signed-nightly' }
              @{ run_cmd( $root, 'cron.list', {} )->{rows} }
        )[0]{signed},
        'valid',
        'cron.list signed'
    );

    my $fire = sub {
        my ($name) = @_;
        $schema->resultset('Cron')
          ->find( { name => $name } )
          ->update( { next_run => \q{now() - interval '10 seconds'} } );
        return ( grep { $_->{name} eq $name } @{ $daemon->{cron}->fire_due } )
          [0];
    };
    my $fired_signed = $fire->('signed-nightly');
    like( $fired_signed->{status}, qr/\Acreated job/, 'signed cron fires' );
    my $cron_made = $schema->resultset('Job')->find( $fired_signed->{job_id} );
    is( $cron_made->awaiting_signatures, 0, 'its job is not held' );
    my $cron_task_id = ( $cron_made->tasks->all )[0]->id;
    my $picked_cron =
      $t->post_ok( "/api/v1/task/$cron_task_id/pickup" => \%auth_new )
      ->status_is(200)
      ->tx->res->json;
    is(
        $picked_cron->{cron_signed}{payload},
        $cron_payload->{payload},
        'cron payload handed out'
    );
    like(
        $picked_cron->{cron_signed}{signatures}[0],
        qr/BEGIN SSH SIGNATURE/,
        'cron signature handed out'
    );
    is( $picked_cron->{job_details}{env}{PASS}, 'one', 'secret filled in' );
    $t->post_ok( "/api/v1/task/$cron_task_id/finish" => \%auth_new => form =>
          { state => 'ok', exit => 0 } )->status_is(200);
    like(
        $fire->('often')->{status},
        qr/\Askipped, not signed: it has not been signed/,
        'unsigned cron skipped'
    );

    is(
        run_cmd( $root, 'cron.edit',
            { name => 'signed-nightly', schedule => '0 4 * * *' } )
          ->{signature_changed},
        0,
        'schedule is not signed'
    );
    is(
        run_cmd(
            $root,
            'cron.edit',
            {
                name        => 'signed-nightly',
                job_details =>
                  { run => 'other', secret_env => { PASS => 'cron_pass' } }
            }
        )->{signature_changed},
        1,
        'changing what is signed says so'
    );
    like(
        $fire->('signed-nightly')->{status},
        qr/\Askipped, not signed: what is signed has changed/,
        'changed cron skipped'
    );
    my $again = run_cmd( $root, 'cron.payload', { name => 'signed-nightly' } );
    isnt( $again->{payload}, $cron_payload->{payload},
        'a new payload to sign' );
    run_cmd(
        $root,
        'cron.sign',
        {
            name      => 'signed-nightly',
            payload   => $again->{payload},
            signature => $sign->( $again->{payload}, 'signer' )
        }
    );
    is_deeply(
        run_cmd( $root, 'secret.edit',
            { name => 'cron_pass', value_base64 => $b64->('two') } )
          ->{signed_crons},
        ['signed-nightly'],
        'secret edit lists the signed crons it breaks'
    );
    is(
        run_cmd( $root, 'cron.show', { name => 'signed-nightly' } )
          ->{signature}{state},
        'changed',
        'changed secret means signing again'
    );
    ok( run_cmd( $root, 'extend', {} )->{crons}{failing} >= 1,
        'skipped crons count as failing' );
    run_cmd( $root, 'cron.delete', { name => $_ } )
      foreach ( 'often', 'signed-nightly' );
    run_cmd( $root, 'secret.delete', { name => 'cron_pass' } );
    $dn->config->{required_signatures} = 0;

    # templates and crons from files_dir, and signed templates
    my $repo_dir = "$dir/repo";
    mkdir($_) or die $OS_ERROR
      foreach ( $repo_dir, "$repo_dir/jobs", "$repo_dir/jobs/uptime-web",
        "$repo_dir/crons", "$repo_dir/crons/repo-nightly" );
    my $write_repo = sub {
        my ( $path, $content ) = @_;
        open( my $fh, '>', "$repo_dir/$path" ) or die $OS_ERROR;
        print $fh $content;
        close($fh);
    };
    my $job_yaml =
        qq{job_type: shell\ninstance_targets: [ web-01 ]\n}
      . qq{run_timeout: 60\nsign_until: "2999-01-01"\n}
      . qq{job_details:\n  run: uptime\n};
    $write_repo->( 'jobs/uptime-web/job.yaml', $job_yaml );
    $write_repo->( 'crons/repo-nightly/cron.yaml',
        qq{template: uptime-web\nschedule: "0 3 * * *"\n} );
    $dn->config->{files_dir} = $repo_dir;
    my $synced = run_cmd( $root, 'files.sync', {} );
    is_deeply( $synced->{templates}{added}, ['uptime-web'],
        'repo template synced' );
    is_deeply( $synced->{crons}{added}, ['repo-nightly'], 'repo cron synced' );
    is( run_cmd( $root, 'template.show', { name => 'uptime-web' } )
          ->{row}{source},
        'repo', 'marked as from the repo' );
    is_deeply( run_cmd( $root, 'files.sync', {} )->{templates}{changed},
        [], 'syncing again changes nothing' );

    run_cmd( $root, 'template.edit',
        { name => 'uptime-web', run_timeout => 30 } );
    is_deeply( run_cmd( $root, 'files.sync', {} )->{templates}{overwritten},
        ['uptime-web'], 'a CLI edit is put back' );
    is( run_cmd( $root, 'template.show', { name => 'uptime-web' } )
          ->{row}{run_timeout},
        60, 'to what files_dir says' );
    $dn->config->{files_dir_lock} = 1;
    ok(
        !eval {
            run_cmd( $root, 'template.edit',
                { name => 'uptime-web', run_timeout => 30 } );
            1;
        },
        'with files_dir_lock, edits refused'
    );
    like( $EVAL_ERROR, qr/files_dir_lock is set/, 'saying why' );
    ok( !eval { run_cmd( $root, 'cron.delete', { name => 'repo-nightly' } ); 1 },
        'as are deletes of repo crons' );
    $dn->config->{files_dir_lock} = 0;

    # a signature committed with it, by root, whose key is in the table
    $dn->config->{signing_keys}        = 'table';
    $dn->config->{required_signatures} = 1;
    my $dir_payload = Monitoring::Sneck::DangerNoodle::RepoJobs::dir_payload(
        "$repo_dir/jobs/uptime-web");
    is( $dir_payload,
        run_cmd( $root, 'template.payload', { name => 'uptime-web' } )
          ->{payload},
        'the payload from the dir is the server\'s' );
    $write_repo->( 'jobs/uptime-web/job.yaml.root.sig',
        $sign->( $dir_payload, 'signer' ) );
    $write_repo->( 'jobs/uptime-web/job.yaml.jdoe.sig',
        $sign->( $dir_payload, 'signer' ) );
    my $signed_sync = run_cmd( $root, 'files.sync', {} );
    is_deeply(
        $signed_sync->{templates}{signed},
        [ { name => 'uptime-web', user => 'root' } ],
        'committed signature added'
    );
    like( $signed_sync->{templates}{signature_errors}[0]{error},
        qr/not one of your keys/, 'one claimed by another user refused' );
    is( run_cmd( $root, 'template.show', { name => 'uptime-web' } )
          ->{signature}{state},
        'valid', 'so the template is signed' );

    my $template_job = run_cmd( $root, 'job.create', { template => 'uptime-web' } );
    is( $template_job->{row}{awaiting_signatures}, 0, 'a signed template job is not held' );
    is( $template_job->{template_signature}{used},
        1, 'as its template signed it' );
    my $picked_template_job =
      $t->post_ok( "/api/v1/task/$template_job->{tasks}[0]{id}/pickup" =>
          \%auth_new )->status_is(200)->tx->res->json;
    is( $picked_template_job->{template_signed}{payload},
        $dir_payload, 'template payload handed out' );
    my $changed_template_job = run_cmd( $root, 'job.create',
        { template => 'uptime-web', job_details => { run => 'w' } } );
    is( $changed_template_job->{row}{awaiting_signatures},
        1, 'changing what it runs needs signing' );
    like( $changed_template_job->{template_signature}{why},
        qr/details are not those signed/, 'saying why' );
    run_cmd( $root, 'job.cancel', { id => $_ } )
      foreach ( $template_job->{row}{id}, $changed_template_job->{row}{id} );

    $write_repo->( 'jobs/uptime-web/job.yaml',
        $job_yaml =~ s/run_timeout: 60/run_timeout: 90/r );
    my $resync = run_cmd( $root, 'files.sync', {} );
    is_deeply( $resync->{templates}{changed}, ['uptime-web'],
        'a change in the repo' );
    like(
        $resync->{templates}{signature_errors}[0]{error},
        qr/older version of the template/,
        'leaves its old signature behind'
    );
    is( run_cmd( $root, 'template.show', { name => 'uptime-web' } )
          ->{signature}{state},
        'changed', 'so it needs signing again' );

    unlink( glob("$repo_dir/jobs/uptime-web/*"),
        glob("$repo_dir/crons/repo-nightly/*") );
    rmdir($_) foreach ( "$repo_dir/jobs/uptime-web", "$repo_dir/crons/repo-nightly" );
    my $emptied = run_cmd( $root, 'files.sync', {} );
    is_deeply(
        [ $emptied->{templates}{removed}, $emptied->{crons}{removed} ],
        [ [], ['repo-nightly'] ],
        'a removed cron goes, but its template stays while the cron used it'
    );
    is_deeply( run_cmd( $root, 'files.sync', {} )->{templates}{removed},
        ['uptime-web'], 'and goes once it does not' );
    $dn->config->{files_dir}           = '';
    $dn->config->{signing_keys}        = 'any';
    $dn->config->{required_signatures} = 0;

    # removing keys
    ok(
        !eval {
            run_cmd( $ops, 'key.remove',
                { key => $root_key->{row}{fingerprint}, force => 1 } );
            1;
        },
        'force needs key.admin'
    );
    ok(
        !eval {
            run_cmd( $ops, 'key.challenge',
                { action => 'remove', key => $root_key->{row}{fingerprint} } );
            1;
        },
        'can not remove another user\'s key with proof'
    );
    my $remove = run_cmd( $ops, 'key.challenge',
        { action => 'remove', key => $jdoe_key->{row}{fingerprint} } );
    is(
        run_cmd(
            $ops,
            'key.remove',
            {
                challenge_id => $remove->{id},
                signature =>
                  $key_signer->sign_string( $remove->{challenge}, "$dir/second" )
            }
        )->{removed},
        $jdoe_key->{row}{fingerprint},
        'removed with proof'
    );
    is(
        scalar(
            @{
                run_cmd(
                    $ops, 'key.history',
                    { key => $jdoe_key->{row}{fingerprint} }
                )->{rows}
            }
        ),
        2,
        'history of a removed key'
    );
    ok(
        !eval {
            run_cmd( $ops, 'key.history',
                { key => $root_key->{row}{fingerprint} } );
            1;
        },
        'history of another user\'s key needs key.list'
    );
    is(
        run_cmd(
            $root, 'key.remove',
            { key => $root_key->{row}{id}, force => 1 }
        )->{removed},
        $root_key->{row}{fingerprint},
        'admin force removes'
    );
} ## end SKIP:

# audit log
my $json_decoder  = JSON->new;
my @daemon_events = map { $json_decoder->decode($_) } @daemon_audit;
is( Monitoring::Sneck::DangerNoodle::Audit::verify_chain(@daemon_audit),
    undef, 'daemon audit chain holds' );
is( $daemon_events[0]{event}, 'audit.start', 'audit starts' );
my ($created_slug) =
  grep { $_->{event} eq 'slug.create' && $_->{ok} } @daemon_events;
is( $created_slug->{who}, 'nss:root', 'audit who' );
ok( defined( $created_slug->{arg_name} ), 'audit args' );
ok( ( grep { $_->{denied} && $_->{who} eq 'nss:jdoe' } @daemon_events ),
    'denials audited' );
ok( !( grep { $_->{event} eq 'slug.list' && $_->{ok} } @daemon_events ),
    'lookups not audited' );
ok( ( grep { $_->{event} eq 'task.output' && $_->{ok} } @daemon_events ),
    'sensitive reads audited' );
ok( ( grep { $_->{event} eq 'job.create' && !$_->{ok} } @daemon_events ),
    'failures audited' );
my @job_creates =
  grep { $_->{event} eq 'job.create' && $_->{ok} } @daemon_events;
ok( !( grep { $_->{arg_dry_run} } @job_creates ), 'dry runs not audited' );
ok(
    !(
        grep {
            exists( $_->{arg_job_details} ) || exists( $_->{arg_value_base64} )
        } @daemon_events
    ),
    'no details or secret values audited'
);
ok( !( grep { /hunter2|correct horse/ } @daemon_audit ),
    'secret values never in the audit log' );
my @endpoint_events = map { $json_decoder->decode($_) } @endpoint_audit;
is( Monitoring::Sneck::DangerNoodle::Audit::verify_chain(@endpoint_audit),
    undef, 'endpoint audit chain holds' );
ok( ( grep { $_->{event} eq 'agent.register' && $_->{ok} } @endpoint_events ),
    'registration audited' );
ok( ( grep { $_->{event} eq 'agent.auth' && !$_->{ok} } @endpoint_events ),
    'failed auth audited' );
ok( ( grep { $_->{event} eq 'task.pickup' } @endpoint_events ),
    'pickup audited' );
ok(
    (
        grep { $_->{event} eq 'task.finish' && defined( $_->{state} ) }
          @endpoint_events
    ),
    'finish audited'
);
ok(
    (
        grep { $_->{event} eq 'task.pickup' && @{ $_->{secrets} // [] } }
          @endpoint_events
    ),
    'secret names audited at pickup'
);

my $dbh  = $schema->storage->dbh;
my $aged = sub {
    my ( $sql, @bind ) = @_;
    $dbh->do( $sql, undef, @bind );
};
my $count =
  sub { return $dbh->selectrow_array( $_[0], undef, @_[ 1 .. $#_ ] ) };

my $old_job  = $fetch->{row}{id};
my $old_task = $fetch->{tasks}[0]{id};
my $old_dir  = $dn->results_dir( $old_job, $old_task );
ok( -d $old_dir, 'old job has saved output' );
$aged->(
    q{UPDATE jobs SET mtime = now() - interval '400 days' WHERE id = ?},
    $old_job
);
my $pending_job = run_cmd( $root, 'job.create',
    { job_type => 'sneck_fetch', instance_targets => ['web-02'] } )->{row}{id};
$aged->(
    q{UPDATE jobs SET mtime = now() - interval '400 days' WHERE id = ?},
    $pending_job
);

$aged->(q{UPDATE slugs_history SET "time" = now() - interval '400 days'});
my $old_history = $count->('SELECT count(*) FROM slugs_history');

# Every device is back by now, so remove one by hand.
$aged->(q{UPDATE invarea_usb_devices SET present = false WHERE name = '1-1'});
$aged->(
q{UPDATE invarea_usb_devices SET removed_at = now() - interval '400 days' WHERE NOT present}
);
my $old_usb =
  $count->('SELECT count(*) FROM invarea_usb_devices WHERE NOT present');
ok( $old_usb > 0, 'removed inventory to prune' );

$aged->(
q{UPDATE compliance_results SET removed_at = now() - interval '400 days' WHERE NOT present}
);
my $old_results =
  $count->('SELECT count(*) FROM compliance_results WHERE NOT present');
ok( $old_results > 0, 'removed compliance results to prune' );

$aged->(q{UPDATE compliance_scores SET "time" = now() - interval '400 days'});
my $score_groups = $count->(
    'SELECT count(DISTINCT (instance_id, framework)) FROM compliance_scores');
ok( $count->('SELECT count(*) FROM compliance_scores') > $score_groups,
    'old score snapshots to prune' );

$aged->(
q{UPDATE compliance_waivers SET "until" = now() - interval '400 days' WHERE "until" < now()}
);
my $live_waivers =
  $count->('SELECT count(*) FROM compliance_waivers WHERE "until" > now()');

$aged->(
q{UPDATE registration_keys SET mtime = now() - interval '400 days' WHERE remaining = 0}
);
my $regkeys = $count->('SELECT count(*) FROM registration_keys');

my $jobs_history_before  = $count->('SELECT count(*) FROM jobs_history');
my $tasks_history_before = $count->('SELECT count(*) FROM tasks_history');

# 0 keeps a type forever
$dn->config->{prune_waivers} = 0;
my $prune  = Monitoring::Sneck::DangerNoodle::Prune->new( dn => $dn );
my $pruned = $prune->run;
ok( !exists( $pruned->{errors} ), 'prune ran without errors' )
  or diag( explain( $pruned->{errors} ) );
ok( !exists( $pruned->{waivers} ), 'prune_waivers 0 skips waivers' );
ok(
    $count->('SELECT count(*) FROM compliance_waivers WHERE "until" < now()') >
      0,
    'expired waivers kept'
);

is( $pruned->{jobs}, 1, 'old finished job pruned' );
ok( !$schema->resultset('Job')->find($old_job),   'job gone' );
ok( !$schema->resultset('Task')->find($old_task), 'its tasks gone' );
ok( !-e $old_dir,                                 'its saved output gone' );
ok( $schema->resultset('Job')->find($pending_job),
    'unfinished job kept however old' );
is( $count->('SELECT count(*) FROM jobs_history'),
    $jobs_history_before, 'pruned jobs not copied into history' );
is( $count->('SELECT count(*) FROM tasks_history'),
    $tasks_history_before, 'pruned tasks not copied into history' );

ok( $pruned->{history} >= $old_history, 'old history pruned' );
is( $count->('SELECT count(*) FROM slugs_history'), 0, 'slug history gone' );
ok( $count->('SELECT count(*) FROM instances_history') > 0,
    'recent history kept' );

is( $pruned->{inventory}, $old_usb, 'removed inventory pruned' );
is( $count->('SELECT count(*) FROM invarea_usb_devices WHERE present') > 0,
    1, 'present inventory kept' );
is( $pruned->{sneck}, $old_results, 'removed compliance results pruned' );
ok( $count->('SELECT count(*) FROM compliance_results WHERE present') > 0,
    'present results kept' );

is( $count->('SELECT count(*) FROM compliance_scores'),
    $score_groups, 'newest score of each kept' );
ok( $pruned->{scores} > 0, 'old scores pruned' );

is( $pruned->{regkeys}, 1, 'used up regkey pruned' );
is(
    $count->('SELECT count(*) FROM registration_keys'),
    $regkeys - 1,
    'regkey gone'
);

$dn->config->{prune_waivers} = 365;
$pruned = $prune->run;
ok( $pruned->{waivers} > 0, 'expired waivers pruned' );
is( $count->('SELECT count(*) FROM compliance_waivers'),
    $live_waivers, 'live waivers kept' );
ok( !$pruned->{jobs} && !$pruned->{history} && !$pruned->{scores},
    'nothing left to prune' );

# a type's keep_days, arp's being 30, prunes its history even when
# prune_history keeps the rest forever
{
    my $db = $dn->pg->db;
    foreach my $table ( 'invarea_arp_history', 'invarea_cpus_history' ) {
        my $id_column = $table eq 'invarea_arp_history' ? 'invarea_arp_id' : 'invarea_cpus_id';
        $db->query(
            "INSERT INTO $table ( $id_column, \"time\", \"old\", \"new\" ) VALUES ( 0, now() - interval '40 days', '{}', '{}' )"
        );
    }
    local $dn->config->{prune_history} = 0;
    $prune->run;
    is( $count->(q{SELECT count(*) FROM invarea_arp_history WHERE invarea_arp_id = 0}),
        0, 'arp history past its keep_days pruned' );
    is( $count->(q{SELECT count(*) FROM invarea_cpus_history WHERE invarea_cpus_id = 0}),
        1, 'cpus history kept, prune_history being 0' );
    $db->query(q{DELETE FROM invarea_cpus_history WHERE invarea_cpus_id = 0});
}

# package drift, the packages var against the inventory, with pending
# updates kept as update_version, '' for none
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [ @hardware, 'vulnerabilities' ],
            packages       => [
                { name => 'curl', version => '8.9.0', update_version => '8.9.1' },
                { name => 'sudo', version => '1.9.16', update_version => '' },
            ],
            holds          => [ { name => 'sudo' } ],
            oslvm_packages => [
                {
                    oslvm          => 'jail/www',
                    name           => 'nginx',
                    version        => '1.26.1',
                    update_version => ''
                }
            ],
        }
    )->status_is(200);
    is_deeply(
        {
            map { $_->{name} => $_->{update_version} } @{
                run_cmd( $root, 'package.list',
                    { instances => ['web-01'], host => 1 } )->{rows}
            }
        },
        { curl => '8.9.1', sudo => '' },
        'update_version stored, empty kept apart from null'
    );
    is_deeply(
        [
            map { $_->{name} } @{
                run_cmd( $root, 'package.list',
                    { instances => ['web-01'], updates => 1 } )->{rows}
            }
        ],
        ['curl'],
        'package.list updates'
    );

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            packages => {
                state => { curl => 'latest', sudo => 'held', zsh => 'present' },
                jails => {
                    www  => { state => { nginx => 'latest' } },
                    gone => { state => { nginx => 'present' } }
                }
            }
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        {
            map { $_->{name} => $_->{status} }
              grep { $_->{kind} eq 'package' } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            curl              => 'drift',
            sudo              => 'ok',
            zsh               => 'drift',
            'jail/www|nginx'  => 'ok',
            'jail/gone|nginx' => 'unknown',
        },
        'cmdb.drift packages, on the host and in jails'
    );
    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# language modules, one packages var for every OS, mapped names, and
# modules cpan or pip put in
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => {
                %{$current},
                distro         => 'ubuntu',
                distro_version => '24.04',
                distro_like    => 'debian'
            },
            skipped  => [@hardware],
            packages => [
                {
                    name           => 'apache2',
                    version        => '2.4.58',
                    update_version => ''
                },
                {
                    name           => 'python3-requests',
                    version        => '2.31.0',
                    update_version => '',
                    language       => 'python',
                    module         => 'requests'
                },
                {
                    name           => 'libjson-xs-perl',
                    version        => '4.03',
                    update_version => '',
                    language       => 'perl',
                    module         => 'json::xs'
                },
            ],
            vulnerabilities => [
                {
                    package  => 'libjson-xs-perl',
                    version  => '4.03',
                    vuln_id  => 'CVE-2099-7001',
                    severity => 'high'
                }
            ],
            interpreters => [
                {
                    name             => 'perl',
                    path             => '/usr/bin/perl',
                    target           => '/usr/bin/perl',
                    version          => '5.38.2',
                    language         => 'perl',
                    language_version => '5.38'
                },
                {
                    name             => 'python3',
                    path             => '/usr/bin/python3',
                    target           => '/usr/bin/python3.12',
                    version          => '3.12.3',
                    language         => 'python',
                    language_version => '3.12'
                },
            ],
            language_modules => [
                {
                    language         => 'python',
                    language_version => '3.12',
                    module           => 'httpie',
                    version          => '3.2.4',
                    source           => 'manual',
                    path             =>
'/usr/local/lib/python3.12/dist-packages/httpie-3.2.4.dist-info/METADATA'
                },
            ],
            oslvm_interpreters => [
                {
                    oslvm            => 'jail/www',
                    name             => 'php',
                    language         => 'php',
                    language_version => '8.3',
                    version          => '8.3.14'
                }
            ],
        }
      )
      ->status_is(200)
      ->json_is( '/changes/interpreters/added'       => 2 )
      ->json_is( '/changes/language_modules/added'   => 1 )
      ->json_is( '/changes/oslvm_interpreters/added' => 1 );
    is(
        run_cmd(
            $root, 'inventory.show',
            { name => 'www:web:web-01', type => 'system' }
        )->{system}{distro_like},
        'debian',
        'distro_like stored'
    );
    is_deeply(
        [
            map { $_->{module} } @{
                run_cmd( $root, 'inventory.show',
                    { name => 'www:web:web-01', type => 'language_modules' } )
                  ->{language_modules}
            }
        ],
        ['httpie'],
        'language modules stored'
    );

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            packages => {
                state => {
                    apache              => 'latest',
                    'python:requests'   => 'present',
                    'python:httpie'     => 'present',
                    'python:flask'      => 'present',
                    'perl:JSON::XS'     => 'present',
                    'perl:Data::Dumper' => 'present',
                },
                mapping =>
                  { apache => { freebsd => 'apache24', debian => 'apache2' } },
                manual => 'unexpected',
                jails  => { www => { state => { 'php:intl' => 'present' } } },
            }
        }
    );
    my $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $sync->{invalid_packages} // [], [], 'module names are valid' );
    is_deeply(
        {
            map  { $_->{name} => [ $_->{status}, $_->{have} ] }
            grep { $_->{kind} eq 'package' } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
            }
        },
        {
            'apache (apache2)' => [ 'ok', 'installed 2.4.58' ],
            'python:requests'  => [ 'ok', 'installed python3-requests 2.31.0' ],
            'python:httpie'    => [ 'ok', 'installed manually 3.2.4' ],
            'python:flask'     => [ 'drift', 'not installed for python 3.12' ],
            'perl:JSON::XS'    => [ 'ok',    'installed libjson-xs-perl 4.03' ],
            'perl:Data::Dumper' => [ 'ok',      'core in perl 5.38.2' ],
            'jail/www|php:intl' => [ 'unknown', '' ],
        },
        'cmdb.drift by module, mapped by the distro it is like'
    );

    my $module_exception = run_cmd(
        $root,
        'vuln_exception.create',
        {
            description => 'JSON::XS only parses our own files',
            until       => '2099-01-01',
            packages    => ['perl:JSON-XS'],
        }
    )->{row};
    is( $module_exception->{covering},
        1, 'a module exception covers its package' );
    my ($module_finding) =
      grep { $_->{vuln_id} eq 'CVE-2099-7001' }
      @{ run_cmd( $root, 'vuln.list', { instances => ['web-01'] } )->{rows} };
    is(
        $module_finding->{exception_id},
        $module_exception->{id},
        'vuln.list shows it'
    );
    run_cmd( $root, 'vuln_exception.delete',
        { id => $module_exception->{id} } );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [ @hardware, 'packages', 'vulnerabilities' ],
        }
    )->status_is(200);
}

# users and groups, the host's and inside jails, and drift against the
# users var
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my %user = (
        name          => 'jdoe',
        uid           => 2001,
        gid           => 2001,
        primary_group => 'jdoe',
        groups        => 'ops',
        home          => '/home/jdoe',
        shell         => '/bin/sh',
        locked        => JSON::false(),
        password_set  => JSON::true(),
        ssh_keys      => '',
    );
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [ @hardware, 'packages', 'vulnerabilities' ],
            users          => [ \%user, { name => 'root', uid => 0, gid => 0 } ],
            groups         => [ { name => 'ops', gid => 2000, members => 'jdoe' } ],
            oslvm_users    => [ { oslvm => 'jail/www', name => 'www', uid => 80, locked => JSON::false() } ],
            oslvm_groups   => [ { oslvm => 'jail/www', name => 'www', gid => 80 } ],
        }
      )
      ->status_is(200)
      ->json_is( '/changes/users/added'       => 2 )
      ->json_is( '/changes/groups/added'      => 1 )
      ->json_is( '/changes/oslvm_users/added' => 1 );
    my $shown = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'users' } );
    is_deeply(
        [ sort( map { $_->{name} } @{ $shown->{users} } ) ],
        [ 'jdoe', 'root' ],
        'host users'
    );

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            users => {
                groups => { ops => { gid => 2000 } },
                users  => {
                    jdoe => { shell => '/bin/bash', groups => ['ops'] },
                    gone => { state => 'absent' },
                },
                jails => { www => { users => { www => { uid => 80 } } } },
            }
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        {
            map { $_->{name} => [ $_->{kind}, $_->{status} ] }
              grep { $_->{kind} eq 'user' || $_->{kind} eq 'group' } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            ops            => [ 'group', 'ok' ],
            jdoe           => [ 'user',  'drift' ],
            gone           => [ 'user',  'ok' ],
            'jail/www|www' => [ 'user',  'ok' ],
        },
        'cmdb.drift users, on the host and in jails'
    );

    # a non-ASCII comment, the CMDB's from UTF-8 and the inventory's as pushed
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [ @hardware, 'packages', 'vulnerabilities' ],
            users          => [ { %user, comment => "Jos\x{e9}" }, { name => 'root', uid => 0, gid => 0 } ],
            groups         => [ { name => 'ops', gid => 2000, members => 'jdoe' } ],
            oslvm_users    => [ { oslvm => 'jail/www', name => 'www', uid => 80, locked => JSON::false() } ],
            oslvm_groups   => [ { oslvm => 'jail/www', name => 'www', gid => 80 } ],
        }
    )->status_is(200);
    $write_system->(
        'web-01',
        { %web01_vars, users => { users => { jdoe => { comment => "Jos\x{e9}", groups => ['ops'] } } } }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    is(
        $schema->resultset('CmdbSystem')->find( { full_name => 'www:web:web-01' } )->vars->{users}{users}{jdoe}{comment},
        "Jos\x{e9}", 'a CMDB var read as UTF-8'
    );
    is_deeply(
        [
            map { $_->{status} }
              grep { $_->{kind} eq 'user' && $_->{name} eq 'jdoe' } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        ],
        ['ok'],
        'and matching the same comment in the inventory'
    );

    # what uses a secret, and which hosts still have its old value
    {
        run_cmd( $root, 'secret.create', { name => 'jdoe_pw', value_base64 => $b64->('$6$salt$hash') } );
        $write_system->(
            'web-01',
            { %web01_vars, users => { users => { jdoe => { password_hash_secret => 'jdoe_pw' } } } }
        );
        run_cmd( $root, 'cmdb.sync', {} );
        run_cmd(
            $root,
            'template.create',
            {
                name             => 'pw-check',
                job_type         => 'shell',
                instance_targets => ['web-01'],
                job_details      => { run => 'true', secret_env => { PW => 'jdoe_pw' } }
            }
        );
        my $where = run_cmd( $root, 'secret.where', { name => 'jdoe_pw' } );
        is_deeply(
            [ map { join( ' ', $_->{system}, $_->{full_name}, @{ $_->{via} }, $_->{stale} ) } @{ $where->{systems} } ],
            ['www:web:web-01 www:web:web-01 users 1'],
            'secret.where finds the system naming it, stale as nothing put it on'
        );
        is_deeply( [ @{$where}{qw(hosts stale)}, $where->{templates} ], [ 1, 1, ['pw-check'] ], 'the counts and template' );
        my $user_job = run_cmd( $root, 'job.create', { job_type => 'user_config', instance_targets => ['web-01'] } );
        $dn->pg->db->query( q{UPDATE tasks SET state = 'ok', notify_time = now() + interval '1 second' WHERE id = ?},
            $user_job->{tasks}[0]{id} );
        $where = run_cmd( $root, 'secret.where', { name => 'jdoe_pw' } );
        is( $where->{systems}[0]{stale}, 0, 'not stale once a user_config put it on' );
        ok( defined( $where->{systems}[0]{applied} ), 'when' );
        ok( !eval { run_cmd( $ops, 'secret.where', { name => 'jdoe_pw' } ); 1 }, 'secret.where needs secret.list' );

        # crons and templates only as far as cron.list and template.list cover them
        run_cmd( $root, 'cron.create',
            { name => 'pw-cron', schedule => '0 3 * * *', template => 'pw-check', instance_targets => ['nothing-*'] } );
        is_deeply( run_cmd( $root, 'secret.where', { name => 'jdoe_pw' } )->{crons}, ['pw-cron'], 'the cron' );
        my @where_acl = map { run_cmd( $root, 'acl.create', { nss_groups => ['ops'], %{$_} } )->{row}{id} } (
            { permission => 'secret.list' },
            { permission => 'template.list', instances => ['web-01'] },
        );
        my $ops_where = run_cmd( $ops, 'secret.where', { name => 'jdoe_pw' } );
        is_deeply( [ $ops_where->{crons}, $ops_where->{templates} ], [ [], [] ],
            'no cron matching nothing for a scoped cron.list, nor templates for a scoped template.list' );
        run_cmd( $root, 'acl.delete', { id => $_ } ) foreach (@where_acl);
        run_cmd( $root, 'cron.delete', { name => 'pw-cron' } );
        run_cmd( $root, 'template.delete', { name => 'pw-check' } );
        run_cmd( $root, 'job.cancel', { id => $user_job->{row}{id} } );
    }

    # a password secret that does not exist refuses the job
    $write_system->(
        'web-01',
        {
            %web01_vars,
            users => { users => { jdoe => { password_hash_secret => 'no_such_pw' } } }
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.create',
                {
                    job_type         => 'user_config',
                    instance_targets => ['web-01'],
                    dry_run          => 1
                }
            );
            1;
        },
        'user_config with a missing password secret refused'
    );
    like( $EVAL_ERROR, qr/no secret named "no_such_pw"/, 'saying which' );
    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# sysctls and kernel modules, and drift against the kernel var
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [ @hardware, 'packages', 'vulnerabilities' ],
            sysctls        => [
                {
                    name      => 'kern.ipc.somaxconn',
                    value     => '128',
                    persisted => '4096'
                },
                { name => 'vm.swappiness', value => '10', persisted => '10' },
            ],
            kernel_modules => [
                {
                    name      => 'zfs',
                    loaded    => JSON::true(),
                    builtin   => JSON::false(),
                    persisted => JSON::true(),
                    refs      => 1
                },
            ],
        }
      )
      ->status_is(200)
      ->json_is( '/changes/sysctls/added'        => 2 )
      ->json_is( '/changes/kernel_modules/added' => 1 );

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            kernel => {
                sysctl => {
                    set => { 'kern.ipc.somaxconn' => 4096, 'vm.swappiness' => 10 }
                },
                modules => { zfs => 'present', if_wg => 'present' },
            }
        }
    );

    # a dry run says what the change would do
    my $preview = run_cmd( $root, 'cmdb.sync', { dry_run => 1 } )->{preview};
    my ($web01_preview) = grep { $_->{full_name} eq 'www:web:web-01' } @{ $preview->{hosts} };
    is_deeply(
        [ map { join( ' ', $_->{kind}, $_->{name}, $_->{risky} ) } @{ $web01_preview->{would} } ],
        [ 'module if_wg 1', 'sysctl kern.ipc.somaxconn 1' ],
        'cmdb.sync dry run previews the rows a run would act on, risky'
    );
    is_deeply( [ @{ $preview->{would_kinds} }{qw(module sysctl)}, $preview->{risky} ], [ 1, 1, 2 ], 'and counts them' );
    ok( !exists( run_cmd( $root, 'cmdb.sync', { dry_run => 1 } )->{vars_changes} ), 'the vars are not handed back' );
    ok( !eval { run_cmd( $root, 'cmdb.sync', { dry_run => 1, dir => $cmdb_dir } ); 1 },
        'dir needs cmdb_preview_root' );
    $dn->config->{cmdb_preview_root} = File::Basename::dirname($cmdb_dir);
    ok( defined( run_cmd( $root, 'cmdb.sync', { dry_run => 1, dir => $cmdb_dir } )->{preview} ),
        'a dir under it is read' );
    ok( !eval { run_cmd( $root, 'cmdb.sync', { dry_run => 1, dir => '/' } ); 1 }, 'one outside it is not' );
    ok( !eval { run_cmd( $root, 'cmdb.sync', { dir => $cmdb_dir } ); 1 },        'dir is only for a dry run' );
    $dn->config->{cmdb_preview_root} = '';

    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        {
            map { $_->{name} => [ $_->{kind}, $_->{status} ] }
              grep { $_->{kind} eq 'sysctl' || $_->{kind} eq 'module' } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            'kern.ipc.somaxconn' => [ 'sysctl', 'drift' ],
            'vm.swappiness'      => [ 'sysctl', 'ok' ],
            zfs                  => [ 'module', 'ok' ],
            if_wg                => [ 'module', 'drift' ],
        },
        'cmdb.drift sysctls and modules'
    );

    # DN_WHEN no longer does anything, sync only says so
    my $kernel_rows = sub {
        return [ sort map { $_->{name} } grep { $_->{kind} eq 'sysctl' || $_->{kind} eq 'module' }
              @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} } ];
    };
    my %kernel_var = ( sysctl => { set => { 'vm.swappiness' => 10 } } );
    $write_system->( 'web-01', { %web01_vars, kernel => \%kernel_var, DN_WHEN => { kernel => '!kernel_modules=name=zfs' } } );
    is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{ignored_when}, ['www:web:web-01'], 'a DN_WHEN listed by sync' );
    is_deeply( $kernel_rows->(), ['vm.swappiness'], 'and the var applies anyways' );
    $write_system->( 'web-01', \%web01_vars );
    is_deeply( run_cmd( $root, 'cmdb.sync', {} )->{ignored_when}, [], 'none listed without one' );
    $dn->config->{cmdb_dir} = '';
}

# the BMC, its LAN channels, and its users
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my $bmc_push = sub {
        my (%sections) = @_;
        return $t->post_ok(
            '/api/v1/inventory' => \%web01_auth => json => {
                format_version => 1,
                system         => $current,
                skipped        => [
                    @hardware, 'packages', 'vulnerabilities', 'sysctls',
                    'kernel_modules'
                ],
                %sections,
            }
        )->status_is(200);
    };
    my %bmc = (
        bmc => [
            {
                device            => '/dev/ipmi0',
                interface         => 'KCS',
                device_id         => '32',
                firmware_revision => '1.71',
                ipmi_version      => '2.0',
                manufacturer_id   => '10876',
                manufacturer_name => 'Supermicro',
                product_id        => '2167',
            }
        ],
        bmc_lan => [
            {
                channel   => 1,
                ip_source => 'static',
                ip        => '198.51.100.20',
                netmask   => '255.255.255.0',
                gateway   => '198.51.100.1',
                mac       => '0C:C4:7A:00:00:01',
                vlan_id   => undef,
                raw       => { cipher_suites => '1,2,3' },
            }
        ],
        bmc_users => [
            {
                channel        => 1,
                user_id        => 2,
                name           => 'ADMIN',
                enabled        => JSON::true(),
                privilege      => 'administrator',
                ipmi_messaging => JSON::true(),
                link_auth      => JSON::true(),
                callin         => JSON::true(),
            },
            {
                channel        => 1,
                user_id        => 3,
                name           => 'monitor',
                enabled        => undef,
                privilege      => 'user',
                ipmi_messaging => JSON::true(),
                link_auth      => JSON::false(),
                callin         => JSON::false(),
            },
        ],
    );
    $bmc_push->(%bmc)
      ->json_is( '/changes/bmc/added'       => 1 )
      ->json_is( '/changes/bmc_lan/added'   => 1 )
      ->json_is( '/changes/bmc_users/added' => 2 );

    my $show = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'bmc' } );
    is( $show->{bmc}[0]{firmware_revision}, '1.71', 'bmc stored' );
    is( $show->{bmc}[0]{key},               'bmc',  'bmc key' );
    my $lan = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'bmc_lan' } )->{bmc_lan}[0];
    is( $lan->{mac},     '0c:c4:7a:00:00:01', 'bmc_lan mac lower cased' );
    is( $lan->{vlan_id}, undef,               'bmc_lan no VLAN' );
    is( $lan->{key},     'bmc_lan|1',                 'bmc_lan key' );
    my $users = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'bmc_users' } )->{bmc_users};
    is_deeply(
        { map { $_->{key} => [ $_->{name}, $_->{enabled} ] } @{$users} },
        { 'bmc_users|1|2' => [ 'ADMIN', 1 ], 'bmc_users|1|3' => [ 'monitor', undef ] },
        'bmc_users stored, enabled unknown kept null'
    );

    my @found = grep { $_->{type} eq 'bmc_lan' } @{
        run_cmd( $root, 'inventory.find', { value => '198.51.100.20' } )
          ->{rows}
    };
    is( scalar(@found), 1, 'find by BMC IP' );
    is( $found[0]{full_name}, 'www:web:web-01', 'find by BMC IP, instance' );
    is_deeply( $found[0]{matched}, ['ip'], 'find by BMC IP, matched' );
    @found = grep { $_->{type} eq 'bmc_lan' } @{
        run_cmd( $root, 'inventory.find', { value => '0C:C4:7A:00:00:01' } )
          ->{rows}
    };
    is( scalar(@found), 1, 'find by BMC MAC' );

    my @listed = @{
        run_cmd( $root, 'inventory.list',
            { type => 'bmc_users', instances => ['web-01'] } )->{rows}
    };
    is( scalar(@listed), 2, 'list bmc_users' );

    # a firmware update, the second user disabled
    $bmc{bmc}[0]{firmware_revision} = '1.73';
    $bmc{bmc_users}[1]{enabled} = JSON::false();
    $bmc_push->(%bmc)
      ->json_is( '/changes/bmc/changed'         => 1 )
      ->json_is( '/changes/bmc_lan/unchanged'   => 1 )
      ->json_is( '/changes/bmc_users/changed'   => 1 )
      ->json_is( '/changes/bmc_users/unchanged' => 1 );
    my $bmc_history = run_cmd( $root, 'inventory.history',
        { name => 'www:web:web-01', type => 'bmc' } );
    is( scalar( @{ $bmc_history->{rows} } ), 2, 'bmc history, made and updated' );
    is( $bmc_history->{rows}[-1]{new}{firmware_revision},
        '1.73', 'bmc history has the new firmware' );

    # could not be read, left alone
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [
                @hardware, 'packages', 'vulnerabilities', 'sysctls',
                'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users'
            ],
        }
    )->status_is(200)->json_hasnt('/changes/bmc');
    is(
        scalar(
            @{
                run_cmd( $root, 'inventory.show',
                    { name => 'www:web:web-01', type => 'bmc_users' } )
                  ->{bmc_users}
            }
        ),
        2,
        'skipped, bmc_users left alone'
    );

    # no BMC any more
    $bmc_push->( bmc => [], bmc_lan => [], bmc_users => [] )
      ->json_is( '/changes/bmc/removed'       => 1 )
      ->json_is( '/changes/bmc_lan/removed'   => 1 )
      ->json_is( '/changes/bmc_users/removed' => 2 );

    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            bmc            => [ {}, {} ],
        }
    )->status_is(400);
}

# bmc_config, the bmc var against the BMC inventory, and its password secrets
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [
                @hardware, 'packages', 'vulnerabilities', 'sysctls',
                'kernel_modules'
            ],
            bmc     => [ { device => '/dev/ipmi0', firmware_revision => '1.71' } ],
            bmc_lan => [
                {
                    channel   => 1,
                    ip_source => 'static',
                    ip        => '198.51.100.30',
                    netmask   => '255.255.255.0',
                    raw       => { cipher_suite_privileges => 'aaaaaXXXXXXXXXX' }
                }
            ],
            bmc_users => [
                {
                    channel        => 1,
                    user_id        => 2,
                    name           => 'ADMIN',
                    enabled        => JSON::true(),
                    privilege      => 'administrator',
                    ipmi_messaging => JSON::true()
                }
            ],
        }
    )->status_is(200);

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            bmc => {
                users => {
                    ADMIN => { state => 'disabled' },
                    ops   => {
                        privilege       => 'administrator',
                        password_secret => 'bmc_ops'
                    },
                },
                cipher_suite_privileges => { 1 => 'XaaaXXaaaXXaaXX' },
            }
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        {
            map { $_->{kind} . '/' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\Abmc_/ } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            'bmc_user/ADMIN'      => 'drift',
            'bmc_user/ops'        => 'drift',
            'bmc_cipher_suites/1' => 'drift',
        },
        'cmdb.drift bmc'
    );

    ok(
        !eval {
            run_cmd(
                $root,
                'job.create',
                {
                    job_type         => 'bmc_config',
                    instance_targets => ['web-01'],
                    dry_run          => 1
                }
            );
            1;
        },
        'bmc_config with a missing password secret refused'
    );
    like( $EVAL_ERROR, qr/no secret named "bmc_ops"/, 'saying which' );

    run_cmd(
        $root,
        'secret.create',
        {
            name         => 'bmc_ops',
            value_base64 => $b64->('s3cret!x'),
            instances    => ['web-01'],
        }
    );
    my $dry = run_cmd(
        $root,
        'job.create',
        {
            job_type          => 'bmc_config',
            instance_targets  => ['web-01'],
            allow_bmc_network => 1,
            dry_run           => 1
        }
    );
    ok( defined($dry), 'bmc_config with the secret there' );

    ok( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{bmc_config}, 'bmc_config is a job type' );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# how it keeps time, and its time servers
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my $time_push = sub {
        my (%sections) = @_;
        return $t->post_ok(
            '/api/v1/inventory' => \%web01_auth => json => {
                format_version => 1,
                system         => $current,
                skipped        => [
                    @hardware, 'packages', 'vulnerabilities', 'sysctls',
                    'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users'
                ],
                %sections,
            }
        )->status_is(200);
    };
    my %time = (
        time => [
            {
                timezone  => 'America/Chicago',
                rtc_local => JSON::false(),
                daemon    => 'chrony',
                running   => JSON::true(),
                enabled   => JSON::true(),
                synced    => JSON::true(),
                stratum   => 2,
                reference => 'pool.example.com',
                others    => 'timesyncd',
                raw       => { version => '4.6.1' },
            }
        ],
        time_servers => [
            {
                name       => 'pool.example.com',
                kind       => 'pool',
                configured => JSON::true(),
                in_use     => JSON::true(),
                selected   => JSON::true(),
                raw        => { addresses => [ '192.0.2.1', '192.0.2.2' ] },
            },
            {
                name       => 'ntp.example.com',
                kind       => 'server',
                configured => JSON::true(),
                in_use     => undef,
                selected   => JSON::false(),
            },
        ],
    );
    $time_push->(%time)
      ->json_is( '/changes/time/added'         => 1 )
      ->json_is( '/changes/time_servers/added' => 2 );

    my $time_row = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'time' } )->{time}[0];
    is_deeply(
        [ @{$time_row}{qw(key timezone daemon synced stratum others)} ],
        [ 'time', 'America/Chicago', 'chrony', 1, 2, 'timesyncd' ],
        'time stored'
    );
    my $servers = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'time_servers' } )->{time_servers};
    is_deeply(
        { map { $_->{key} => [ $_->{kind}, $_->{in_use} ] } @{$servers} },
        {
            'time_servers|pool.example.com' => [ 'pool',   1 ],
            'time_servers|ntp.example.com'  => [ 'server', undef ]
        },
        'time_servers stored, in_use unknown kept null'
    );
    is(
        scalar(
            @{
                run_cmd( $root, 'inventory.list',
                    { type => 'time', instances => ['web-01'] } )->{rows}
            }
        ),
        1,
        'list time'
    );

    # out of sync, timesyncd stopped, a server dropped
    $time{time}[0]{synced} = JSON::false();
    $time{time}[0]{others} = '';
    pop( @{ $time{time_servers} } );
    $time_push->(%time)
      ->json_is( '/changes/time/changed'           => 1 )
      ->json_is( '/changes/time_servers/unchanged' => 1 )
      ->json_is( '/changes/time_servers/removed'   => 1 );
    my $time_history = run_cmd( $root, 'inventory.history',
        { name => 'www:web:web-01', type => 'time' } );
    is( scalar( @{ $time_history->{rows} } ),
        2, 'time history, made and updated' );
    is( $time_history->{rows}[-1]{new}{synced},
        JSON::false(), 'time history has it out of sync' );

    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            time           => [ {}, {} ],
        }
    )->status_is(400);
}

# automatic updates and name resolution
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my $push = sub {
        my (%sections) = @_;
        return $t->post_ok(
            '/api/v1/inventory' => \%web01_auth => json => {
                format_version => 1,
                system         => $current,
                skipped        => [
                    @hardware, 'packages', 'vulnerabilities', 'sysctls',
                    'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
                    'time_servers'
                ],
                %sections,
            }
        )->status_is(200);
    };
    my %sections = (
        auto_updates => [
            {
                tool    => 'unattended-upgrades',
                enabled => JSON::true(),
                policy  => 'security',
                apply   => 'install',
                reboot  => 'never',
                raw     => { origins => ['${distro_id}:${distro_codename}-security'] },
            }
        ],
        resolver => [
            {
                manager        => 'systemd-resolved',
                stub           => JSON::true(),
                search         => 'lab.example.com,example.com',
                options        => 'edns0,trust-ad',
                nsswitch_hosts => 'files dns',
            }
        ],
        dns_servers => [
            { address => '192.0.2.53', link => 'eth0', position => 1 },
            { address => '192.0.2.54', link => undef,  position => 2 },
        ],
        hosts_entries => [
            { address => '192.0.2.10', names => 'db1.example.com,DB1' },
        ],
    );
    $push->(%sections)
      ->json_is( '/changes/auto_updates/added'  => 1 )
      ->json_is( '/changes/resolver/added'      => 1 )
      ->json_is( '/changes/dns_servers/added'   => 2 )
      ->json_is( '/changes/hosts_entries/added' => 1 );

    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    is_deeply(
        [ @{ $show->('auto_updates')->[0] }{qw(key tool enabled policy apply)} ],
        [ 'auto_updates', 'unattended-upgrades', 1, 'security', 'install' ],
        'auto_updates stored'
    );
    is_deeply(
        [ @{ $show->('resolver')->[0] }{qw(manager stub search options)} ],
        [ 'systemd-resolved', 1, 'lab.example.com,example.com', 'edns0,trust-ad' ],
        'resolver stored, search kept in order'
    );
    is_deeply(
        { map { $_->{key} => [ $_->{position}, $_->{link} ] } @{ $show->('dns_servers') } },
        { 'dns_servers|192.0.2.53' => [ 1, 'eth0' ], 'dns_servers|192.0.2.54' => [ 2, undef ] },
        'dns_servers stored'
    );
    is( $show->('hosts_entries')->[0]{names}, 'db1,db1.example.com', 'hosts names as a list' );
    my $found = run_cmd( $root, 'inventory.find', { value => '192.0.2.54' } );
    is_deeply( [ map { @{ $_->{matched} } } @{ $found->{rows} } ], ['address'], 'find a nameserver' );
    $found = run_cmd( $root, 'inventory.find', { value => 'db1.example.com' } );
    is_deeply( [ map { @{ $_->{matched} } } @{ $found->{rows} } ], ['names'], 'find a hosts name' );

    # the order changed, and a hosts entry dropped
    $sections{dns_servers}[0]{position} = 2;
    $sections{dns_servers}[1]{position} = 1;
    $sections{hosts_entries} = [];
    $push->(%sections)
      ->json_is( '/changes/dns_servers/changed'   => 2 )
      ->json_is( '/changes/hosts_entries/removed' => 1 )
      ->json_is( '/changes/auto_updates/unchanged' => 1 );

    # skipped leaves them be
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [
                @hardware, 'packages', 'vulnerabilities', 'sysctls',
                'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
                'time_servers', 'auto_updates', 'resolver', 'dns_servers',
                'hosts_entries'
            ],
        }
    )->status_is(200);
    is( scalar( @{ $show->('dns_servers') } ), 2, 'skipped, kept' );
}

# how it boots, its boot loader settings, and boot environments
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my @boot_skipped = (
        @hardware, 'packages', 'vulnerabilities', 'sysctls', 'kernel_modules',
        'bmc', 'bmc_lan', 'bmc_users', 'time', 'time_servers'
    );
    my $boot_push = sub {
        my (%sections) = @_;
        my $skipped = delete( $sections{skipped} ) // [];
        return $t->post_ok(
            '/api/v1/inventory' => \%web01_auth => json => {
                format_version => 1,
                system         => $current,
                skipped        => [ @boot_skipped, @{$skipped} ],
                %sections,
            }
        )->status_is(200);
    };
    my %boot = (
        boot => [
            {
                firmware    => 'uefi',
                secure_boot => JSON::false(),
                tpm         => JSON::true(),
                tpm_version => '2.0',
                loader      => 'loader',
                raw         => { boot_current => 'FreeBSD', boot_order => ['FreeBSD'] },
            }
        ],
        boot_settings => [
            { source => '/boot/loader.conf', name => 'autoboot_delay', value => '2' },
            { source => '/boot/loader.conf', name => 'hw.usb.no_boot_wait', value => '' },
            { source => '/boot/loader.conf.local', name => 'autoboot_delay', value => '5' },
        ],
        boot_environments => [
            { name => 'default', active => JSON::true(), active_reboot => JSON::true(), temporary => JSON::false(), created => '2026-01-15 10:22' },
        ],
    );
    $boot_push->(%boot)
      ->json_is( '/changes/boot/added'              => 1 )
      ->json_is( '/changes/boot_settings/added'     => 3 )
      ->json_is( '/changes/boot_environments/added' => 1 );

    my $boot_row = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'boot' } )->{boot}[0];
    is_deeply(
        [ @{$boot_row}{qw(key firmware secure_boot tpm tpm_version loader cmdline)} ],
        [ 'boot', 'uefi', 0, 1, '2.0', 'loader', undef ],
        'boot stored'
    );
    my $settings = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'boot_settings' } )->{boot_settings};
    is_deeply(
        { map { $_->{key} => $_->{value} } @{$settings} },
        {
            'boot_settings|/boot/loader.conf|autoboot_delay'       => '2',
            'boot_settings|/boot/loader.conf|hw.usb.no_boot_wait'  => '',
            'boot_settings|/boot/loader.conf.local|autoboot_delay' => '5',
        },
        'boot_settings keyed by file and name, empty value kept'
    );
    is(
        scalar(
            @{
                run_cmd( $root, 'inventory.list',
                    { type => 'boot_settings', instances => ['web-01'] } )->{rows}
            }
        ),
        3,
        'list boot_settings'
    );

    # a new BE active on reboot, Secure Boot turned on
    $boot{boot}[0]{secure_boot} = JSON::true();
    $boot{boot_environments}[0]{active_reboot} = JSON::false();
    push(
        @{ $boot{boot_environments} },
        { name => '14.3-p4', active => JSON::false(), active_reboot => JSON::true(), temporary => JSON::false(), created => '2026-10-27 22:00' }
    );
    $boot_push->(%boot)
      ->json_is( '/changes/boot/changed'              => 1 )
      ->json_is( '/changes/boot_settings/unchanged'   => 3 )
      ->json_is( '/changes/boot_environments/changed' => 1 )
      ->json_is( '/changes/boot_environments/added'   => 1 );
    my $be_history = run_cmd( $root, 'inventory.history',
        { name => 'www:web:web-01', type => 'boot_environments' } );
    is( scalar( @{ $be_history->{rows} } ), 3, 'boot_environments history, 2 made and 1 changed' );

    # environments not read, left alone
    $boot_push->( %boot, boot_environments => [], skipped => ['boot_environments'] )
      ->json_hasnt('/changes/boot_environments');
    is(
        scalar(
            @{
                run_cmd( $root, 'inventory.show',
                    { name => 'www:web:web-01', type => 'boot_environments' } )->{boot_environments}
            }
        ),
        2,
        'boot_environments skipped, left alone'
    );

    # moved to UFS, so none
    $boot_push->( %boot, boot_environments => [] )->json_is( '/changes/boot_environments/removed' => 2 );

    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            boot           => [ {}, {} ],
        }
    )->status_is(400);
}

# NIC and GPU firmware
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my $firmware_push = sub {
        my (%sections) = @_;
        return $t->post_ok(
            '/api/v1/inventory' => \%web01_auth => json => {
                format_version => 1,
                system         => $current,
                skipped        => [
                    @hardware, 'packages', 'vulnerabilities', 'sysctls',
                    'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
                    'time_servers', 'boot', 'boot_settings', 'boot_environments'
                ],
                %sections,
            }
        )->status_is(200);
    };
    my @firmware = (
        {
            kind        => 'nic',
            device      => 'ens1f0',
            pci_address => '0000:5e:00.0',
            vendor      => 'Mellanox Technologies',
            model       => 'MT27800 Family [ConnectX-5]',
            driver      => 'mlx5_core',
            firmware    => '16.35.2000',
            raw         => { versions => { 'fw.version' => '16.35.2000' } },
        },
        {
            kind           => 'gpu',
            device         => '0000:01:00.0',
            pci_address    => '0000:01:00.0',
            vendor         => 'NVIDIA Corporation',
            model          => 'GA106 [GeForce RTX 3060]',
            driver         => 'nvidia',
            driver_version => '550.54.14',
            firmware       => '94.06.2f.00.9a',
        },
    );
    $firmware_push->( firmware => \@firmware )
      ->json_is( '/changes/firmware/added' => 2 );

    my $rows = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'firmware' } )->{firmware};
    is_deeply(
        { map { $_->{key} => [ @{$_}{qw(driver driver_version firmware)} ] } @{$rows} },
        {
            'firmware|nic|ens1f0'       => [ 'mlx5_core', undef,       '16.35.2000' ],
            'firmware|gpu|0000:01:00.0' => [ 'nvidia',    '550.54.14', '94.06.2f.00.9a' ],
        },
        'firmware stored, keyed by kind and device'
    );

    my @found = grep { $_->{type} eq 'firmware' } @{
        run_cmd( $root, 'inventory.find', { value => '16.35.2000' } )->{rows}
    };
    is( scalar(@found), 1, 'find by firmware version' );
    is_deeply( $found[0]{matched}, ['firmware'], 'find by firmware version, matched' );
    @found = grep { $_->{type} eq 'firmware' } @{
        run_cmd( $root, 'inventory.find', { value => '550.54.14' } )->{rows}
    };
    is_deeply( $found[0]{matched}, ['driver_version'], 'find by driver version' );

    # a NIC firmware update
    $firmware[0]{firmware} = '16.35.4030';
    $firmware[0]{raw}{versions}{'fw.version'} = '16.35.4030';
    $firmware_push->( firmware => \@firmware )
      ->json_is( '/changes/firmware/changed'   => 1 )
      ->json_is( '/changes/firmware/unchanged' => 1 );
    my $history = run_cmd( $root, 'inventory.history',
        { name => 'www:web:web-01', type => 'firmware' } );
    is( scalar( @{ $history->{rows} } ), 3, 'firmware history, 2 made and 1 updated' );
    is( $history->{rows}[-1]{new}{firmware}, '16.35.4030', 'firmware history has the update' );

    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            firmware       => [ map { {} } 1 .. 1025 ],
        }
    )->status_is(400);
}

# NUMA, hugepages, FRU, UPS, audit, VM disks, package proxies, and the FQDN
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => {
                %{$current},
                fqdn               => 'web-01.example.com',
                fqdn_reverse_match => JSON::true(),
            },
            skipped => [
                ( grep { !/\A(?:filesystems|storage_pools)\z/ } @hardware ), 'packages', 'vulnerabilities', 'sysctls',
                'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
                'time_servers', 'boot', 'boot_settings', 'boot_environments',
                'firmware'
            ],
            filesystems => [
                {
                    mountpoint => '/',
                    fstype     => 'ext4',
                    trim       => JSON::true(),
                    trim_by    => 'mount,fstrim',
                },
                { mountpoint => '/nas', fstype => 'nfs4' },
            ],
            storage_pools =>
              [ { name => 'tank', kind => 'zfs', trim => JSON::false() } ],
            numa_nodes =>
              [ { node => 0, cpus => '0-7', cpu_count => 8, memory => 34359738368 } ],
            hugepages => [
                { size => 2097152, total => 512, free => 128, reserved => 0, surplus => 0 }
            ],
            fru => [
                {
                    fru_id       => '2',
                    name         => 'PSU1',
                    kind         => 'psu',
                    manufacturer => 'SUPERMICRO',
                    part_number  => 'PWS-920P-SQ',
                    serial       => 'P9212CF12AT0123',
                    source       => 'ipmi',
                },
                {
                    fru_id => '0',
                    name   => 'Builtin FRU Device',
                    kind   => 'board',
                    serial => 'To Be Filled By O.E.M.',
                    source => 'ipmi',
                },
            ],
            ups => [
                {
                    software => 'nut',
                    name     => 'rack1',
                    mode     => 'netclient',
                    server   => 'ups1.example.com',
                    role     => 'secondary',
                    shutdown => JSON::true(),
                    running  => JSON::true(),
                }
            ],
            certificates => [
                {
                    path        => '/etc/letsencrypt/live/www.example.org/cert.pem',
                    sources     => 'certbot,nginx',
                    common_name => 'www.example.org',
                    sans        => 'www.example.org,example.org,192.0.2.10',
                    issuer      => 'CN=Example Test CA,O=Example',
                    serial      => '1001',
                    not_before  => '2026-11-05T07:16:39Z',
                    not_after   => '2036-11-02T07:16:39Z',
                    key_type    => 'rsa',
                    key_bits    => 2048,
                    sha256      => '3E4D27AB' x 8,
                    self_signed => JSON::false(),
                    ca          => JSON::false(),
                    chain       => 1,
                },
                {
                    path    => '/etc/nginx/certs/missing.pem',
                    sources => 'nginx',
                    error   => 'not found',
                },
            ],
            audit => [
                {
                    daemon       => 'auditd',
                    running      => JSON::true(),
                    enabled      => JSON::true(),
                    immutable    => JSON::false(),
                    failure      => 'printk',
                    rules        => 12,
                    rules_sha256 => 'AB' x 32,
                }
            ],
            vm_disks => [
                {
                    vm     => 'db1',
                    kind   => 'libvirt',
                    target => 'vda',
                    source => '/var/lib/libvirt/images/db1.qcow2',
                    format => 'qcow2',
                    bus    => 'virtio',
                    size   => 21474836480,
                }
            ],
            package_proxies => [
                {
                    tool   => 'apt',
                    scheme => 'http',
                    proxy  => 'http://proxy.example.com:3128/',
                },
                {
                    tool       => 'apt',
                    scheme     => 'http',
                    applies_to => 'deb.example.com',
                    proxy      => 'DIRECT',
                },
            ],
        }
    )->status_is(200)
      ->json_is( '/changes/fru/added'             => 2 )
      ->json_is( '/changes/certificates/added'    => 2 )
      ->json_is( '/changes/package_proxies/added' => 2 );

    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    my $system = $show->('system');
    is_deeply( [ @{$system}{qw(fqdn fqdn_reverse_match)} ],
        [ 'web-01.example.com', 1 ], 'fqdn in system' );
    is_deeply(
        { map { $_->{key} => [ $_->{trim}, $_->{trim_by} ] } @{ $show->('filesystems') } },
        { 'filesystems|/' => [ 1, 'fstrim,mount' ], 'filesystems|/nas' => [ undef, undef ] },
        'filesystem trim, what sends it sorted'
    );
    is( $show->('storage_pools')->[0]{trim}, 0, 'pool trim' );
    is_deeply(
        { map { $_->{key} => $_->{serial} } @{ $show->('fru') } },
        { 'fru|ipmi|2' => 'P9212CF12AT0123', 'fru|ipmi|0' => undef },
        'fru keyed by source and id, placeholder serial dropped'
    );
    is( $show->('numa_nodes')->[0]{memory}, 34359738368, 'numa node memory' );
    is( $show->('hugepages')->[0]{key},     'hugepages|2097152',   'hugepages keyed by size' );
    my ($ups) = @{ $show->('ups') };
    is_deeply( [ @{$ups}{qw(key role shutdown)} ],
        [ 'ups|nut|rack1|ups1.example.com', 'secondary', 1 ], 'ups' );
    my %certificates = map { $_->{key} => $_ } @{ $show->('certificates') };
    is_deeply(
        [ @{ $certificates{'certificates|/etc/letsencrypt/live/www.example.org/cert.pem'} }{qw(not_after key_bits self_signed sha256)} ],
        [ '2036-11-02T07:16:39Z', 2048, 0, '3e4d27ab' x 8 ],
        'certificate keyed by path, its fingerprint lower cased'
    );
    is( $certificates{'certificates|/etc/nginx/certs/missing.pem'}{error}, 'not found', 'a missing certificate' );
    my ($audit) = @{ $show->('audit') };
    is_deeply( [ @{$audit}{qw(key rules rules_sha256 immutable)} ],
        [ 'audit', 12, 'ab' x 32, 0 ], 'audit, its hash lower cased' );
    is( $show->('vm_disks')->[0]{key}, 'vm_disks|libvirt|db1|vda', 'vm disk keyed by kind, vm, and target' );
    is_deeply(
        [ sort map { $_->{key} } @{ $show->('package_proxies') } ],
        [ 'package_proxies|apt|deb.example.com|http', 'package_proxies|apt||http' ],
        'package proxies keyed by tool, what they apply to, and scheme'
    );

    my @found = grep { $_->{type} eq 'fru' } @{
        run_cmd( $root, 'inventory.find', { value => 'pws-920p-sq' } )->{rows}
    };
    is_deeply( $found[0]{matched}, ['part_number'], 'find a power supply by part number' );
    @found = grep { $_->{type} eq 'ups' } @{
        run_cmd( $root, 'inventory.find', { value => 'ups1.example.com' } )->{rows}
    };
    is( scalar(@found), 1, 'find the instances a UPS server watches over' );
    @found = grep { $_->{type} eq 'certificates' } @{
        run_cmd( $root, 'inventory.find', { value => '3e4d27ab' x 8 } )->{rows}
    };
    is( scalar(@found), 1, 'find a certificate by fingerprint' );
    @found = grep { $_->{type} eq 'certificates' } @{
        run_cmd( $root, 'inventory.find', { value => 'example.org' } )->{rows}
    };
    is( scalar(@found), 1, 'find a certificate by a alt name' );
}

# multipath, VPN tunnels, storage volumes, CPU flags, power settings, and
# virtualization support
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => {
                %{$current},
                cpu_governor    => 'performance',
                cpu_freq_driver => 'intel_pstate',
                cpu_turbo       => JSON::true(),
                cpu_max_mhz     => 4700,
                virt_extensions => 'vmx',
                virt_iommu      => JSON::true(),
                virt_nested     => JSON::false(),
                virt_hypervisor => 'kvm_intel',
            },
            skipped => [
                ( grep { !/\A(?:cpus|storage_pools)\z/ } @hardware ), 'packages',
                'vulnerabilities', 'sysctls', 'kernel_modules', 'bmc',
                'bmc_lan', 'bmc_users', 'time', 'time_servers', 'boot',
                'boot_settings', 'boot_environments', 'firmware'
            ],
            cpus => [ { package_id => 0, flags => 'VMX,aes,avx2,aes' } ],
            storage_pools => [
                { name => 'vg0', kind => 'lvm', members => 'sda2' },
                { name => 'st0', kind => 'gstripe', level => 'stripe', members => 'ada1,ada2' },
            ],
            storage_volumes => [
                {
                    pool   => 'lvm/vg0',
                    name   => 'vm1',
                    device => '/dev/vg0/vm1',
                    size   => 21474836480,
                    type   => 'thin',
                    thin   => JSON::true(),
                    origin => 'pool0',
                    uuid   => 'AbCd-0003',
                },
                { pool => 'lvm/vg0', name => 'pool0', type => 'thin-pool', thin => JSON::false() },
            ],
            multipath => [
                {
                    name         => 'mpatha',
                    wwid         => '3600A098038303053453F463045727A2F',
                    device       => 'dm-3',
                    state        => 'degraded',
                    paths        => 'sdc,sdb',
                    active_paths => 1,
                    total_paths  => 2,
                    failed_paths => 'sdc',
                }
            ],
            vpn_tunnels => [
                {
                    kind     => 'wireguard',
                    name     => 'wg0',
                    role     => 'peer',
                    peer     => 'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=',
                    endpoint => 'vpn.example.com:51820',
                    networks => '10.8.0.0/24,192.0.2.0/24',
                    source   => '/etc/wireguard/wg0.conf',
                }
            ],
        }
    )->status_is(200)
      ->json_is( '/changes/multipath/added'   => 1 )
      ->json_is( '/changes/vpn_tunnels/added' => 1 );

    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    my $system = $show->('system');
    is_deeply(
        [ @{$system}{qw(cpu_governor cpu_freq_driver cpu_turbo cpu_max_mhz cpu_epp)} ],
        [ 'performance', 'intel_pstate', 1, 4700, undef ],
        'cpu power settings in system'
    );
    is_deeply(
        [ @{$system}{qw(virt_extensions virt_iommu virt_nested virt_hypervisor)} ],
        [ 'vmx', 1, 0, 'kvm_intel' ],
        'virtualization support in system'
    );
    is_deeply(
        [ map { [ $_->{key}, $_->{thin}, $_->{origin} ] } sort { $a->{key} cmp $b->{key} } @{ $show->('storage_volumes') } ],
        [ [ 'storage_volumes|lvm/vg0|pool0', 0, undef ], [ 'storage_volumes|lvm/vg0|vm1', 1, 'pool0' ] ],
        'storage volumes keyed by pool and name'
    );
    is_deeply(
        [ sort map { $_->{key} } @{ $show->('storage_pools') } ],
        [ 'storage_pools|gstripe|st0', 'storage_pools|lvm|vg0' ],
        'gstripe pool'
    );
    is( $show->('cpus')->[0]{flags}, 'aes,avx2,vmx', 'cpu flags lower cased, sorted, and unique' );
    my ($multipath) = @{ $show->('multipath') };
    is_deeply(
        [ @{$multipath}{qw(key paths failed_paths active_paths)} ],
        [ 'multipath|3600a098038303053453f463045727a2f', 'sdb,sdc', 'sdc', 1 ],
        'multipath keyed by wwid, paths sorted'
    );
    my ($tunnel) = @{ $show->('vpn_tunnels') };
    is( $tunnel->{key}, 'vpn_tunnels|wireguard|wg0|xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=',
        'vpn tunnel keyed by kind, name, and peer' );

    my @found = grep { $_->{type} eq 'multipath' } @{
        run_cmd( $root, 'inventory.find', { value => '3600a098038303053453f463045727a2f' } )->{rows}
    };
    is( scalar(@found), 1, 'find a LUN by wwid' );
    @found = grep { $_->{type} eq 'vpn_tunnels' } @{
        run_cmd( $root, 'inventory.find', { value => 'vpn.example.com:51820' } )->{rows}
    };
    is( scalar(@found), 1, 'find the hosts with a tunnel to an endpoint' );
}

# crash dumps, the hardware watchdog, and address origin
{
    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    # the addresses it has, sent back as they are plus origin, so what later
    # tests expect of them is kept
    my @addresses = map {
        my $address = $_;
        my %item = map { $_ => $address->{$_} } qw(interface address prefix_length family vhid carp_state);
        $item{origin} = 'static';
        \%item
    } @{ $show->('ip_addresses') };
    push( @addresses,
        { interface => 'eth9', address => '198.51.100.77', prefix_length => 24, family => 'inet',
          origin => 'dhcp', dhcp_server => '198.51.100.1' },
        { interface => 'eth9', address => '2001:db8::77', prefix_length => 64, family => 'inet6',
          origin => 'slaac' } );
    my @skipped = (
        ( grep { $_ ne 'ip_addresses' } @hardware ), 'packages',
        'vulnerabilities', 'sysctls', 'kernel_modules', 'bmc',
        'bmc_lan', 'bmc_users', 'time', 'time_servers', 'boot',
        'boot_settings', 'boot_environments', 'firmware'
    );
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => {
                %{ $show->('system') },
                crash_enabled     => JSON::false(),
                crash_requested   => '1G-4G:192M',
                crash_reserved    => 0,
                crash_target      => 'nfs:nas.example.com:/export:/var/crash',
                coredump_storage  => 'none',
                watchdog_device   => 'watchdog0',
                watchdog_driver   => 'iTCO_wdt',
                watchdog_timeout  => 30,
                watchdog_active   => JSON::true(),
                watchdog_nowayout => JSON::false(),
                watchdog_fed_by   => 'systemd',
            },
            skipped      => \@skipped,
            ip_addresses => \@addresses,
        }
    )->status_is(200)->json_is( '/changes/ip_addresses/added' => 2 );

    my $system = $show->('system');
    is_deeply(
        [ @{$system}{qw(crash_enabled crash_requested crash_reserved crash_target crash_device coredump_storage)} ],
        [ 0, '1G-4G:192M', 0, 'nfs:nas.example.com:/export:/var/crash', undef, 'none' ],
        'crash dumps in system, asked for but none reserved'
    );
    is_deeply(
        [ @{$system}{qw(watchdog_device watchdog_driver watchdog_timeout watchdog_active watchdog_nowayout watchdog_fed_by)} ],
        [ 'watchdog0', 'iTCO_wdt', 30, 1, 0, 'systemd' ],
        'watchdog in system'
    );
    my %by_address = map { $_->{address} => $_ } @{ $show->('ip_addresses') };
    is_deeply(
        [ map { [ $by_address{$_}{origin}, $by_address{$_}{dhcp_server} ] } '198.51.100.77', '2001:db8::77' ],
        [ [ 'dhcp', '198.51.100.1' ], [ 'slaac', undef ] ],
        'address origin and DHCP server'
    );

    my @found = grep { $_->{type} eq 'ip_addresses' } @{
        run_cmd( $root, 'inventory.find', { value => '198.51.100.1' } )->{rows}
    };
    is_deeply( [ map { @{ $_->{matched} } } @found ], ['dhcp_server'], 'find the hosts a DHCP server leased to' );

    # the addresses back as they were
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $show->('system'),
            skipped        => \@skipped,
            ip_addresses   => [ grep { $_->{interface} ne 'eth9' } @addresses ],
        }
    )->status_is(200)->json_is( '/changes/ip_addresses/removed' => 2 );
}

# DHCP server scopes, reservations, and leases
{
    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    my @skipped = (
        @hardware, 'packages', 'vulnerabilities', 'sysctls',
        'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
        'time_servers', 'boot', 'boot_settings', 'boot_environments',
        'firmware'
    );
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $show->('system'),
            skipped        => \@skipped,
            dhcp_scopes    => [
                {
                    daemon         => 'kea',
                    family         => 'inet',
                    subnet         => '192.0.2.0/24',
                    interface      => 'eth1',
                    ranges         => '192.0.2.100-192.0.2.200',
                    routers        => '192.0.2.1',
                    dns_servers    => '192.0.2.53,192.0.2.54',
                    lease_time     => 4000,
                    failover       => 'http://192.0.2.11:8000/',
                    source         => '/etc/kea/kea-dhcp4.conf',
                },
                {
                    daemon     => 'dnsmasq',
                    family     => 'inet',
                    subnet     => '192.168.122.0/24',
                    ranges     => '192.168.122.2-192.168.122.254',
                    name       => 'default',
                    managed_by => 'libvirt',
                },
            ],
            dhcp_reservations => [
                { daemon => 'kea', family => 'inet', name => 'nas', mac => '52:54:00:aa:bb:20',
                  ip => '192.0.2.20', scope => '192.0.2.0/24' },
                { daemon => 'kea', family => 'inet', client_id => '01:AA:BB', ip => '192.0.2.21' },
            ],
            dhcp_leases => [
                { daemon => 'kea', family => 'inet', ip => '192.0.2.150', mac => '52:54:00:aa:bb:30',
                  hostname => 'desk1', scope => '192.0.2.0/24' },
            ],
        }
    )->status_is(200)
      ->json_is( '/changes/dhcp_scopes/added'       => 2 )
      ->json_is( '/changes/dhcp_reservations/added' => 2 )
      ->json_is( '/changes/dhcp_leases/added'       => 1 );

    is_deeply(
        [ sort map { $_->{key} } @{ $show->('dhcp_scopes') } ],
        [ 'dhcp_scopes|dnsmasq|192.168.122.0/24|192.168.122.2-192.168.122.254', 'dhcp_scopes|kea|192.0.2.0/24|192.0.2.100-192.0.2.200' ],
        'scopes keyed by daemon, subnet, and ranges'
    );
    my ($kea_scope) = grep { $_->{daemon} eq 'kea' } @{ $show->('dhcp_scopes') };
    is_deeply(
        [ @{$kea_scope}{qw(dns_servers lease_time failover managed_by)} ],
        [ '192.0.2.53,192.0.2.54', 4000, 'http://192.0.2.11:8000/', undef ],
        'scope fields, DNS server order kept'
    );
    is_deeply(
        [ sort map { $_->{key} } @{ $show->('dhcp_reservations') } ],
        [ 'dhcp_reservations|kea|01:aa:bb|192.0.2.21', 'dhcp_reservations|kea|52:54:00:aa:bb:20|192.0.2.20' ],
        'reservations keyed by daemon, MAC else client ID, and address'
    );
    is( $show->('dhcp_leases')->[0]{key}, 'dhcp_leases|kea|192.0.2.150', 'leases keyed by daemon and address' );

    foreach my $search (
        [ '52:54:00:aa:bb:20', 'dhcp_reservations', 'mac' ],
        [ '01:aa:bb',          'dhcp_reservations', 'client_id' ],
        [ 'desk1',             'dhcp_leases',       'hostname' ],
        [ '192.0.2.150',       'dhcp_leases',       'ip' ],
        [ '192.168.122.0/24',  'dhcp_scopes',       'subnet' ],
      )
    {
        my ( $value, $type, $field ) = @{$search};
        my @found = grep { $_->{type} eq $type } @{
            run_cmd( $root, 'inventory.find', { value => $value } )->{rows}
        };
        is_deeply( [ map { @{ $_->{matched} } } @found ], [$field], "find $type by $field" );
    }

    # gone again, so later tests see what they did before
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version    => 1,
            system            => $show->('system'),
            skipped           => \@skipped,
            dhcp_scopes       => [],
            dhcp_reservations => [],
            dhcp_leases       => [],
        }
    )->status_is(200)
      ->json_is( '/changes/dhcp_scopes/removed' => 2 )
      ->json_is( '/changes/dhcp_leases/removed' => 1 );
}

# Wi-Fi radios, interfaces, clients, and the networks seen
{
    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    my @skipped = (
        @hardware, 'packages', 'vulnerabilities', 'sysctls',
        'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
        'time_servers', 'boot', 'boot_settings', 'boot_environments',
        'firmware'
    );
    my $client = sub {
        my ( $mac, $signal, $bitrate ) = @_;
        return { interface => 'phy0-ap0', mac => $mac, signal => $signal, tx_bitrate => $bitrate,
            rx_bitrate => 6, connected_time => 120, inactive_ms => 40, authorized => JSON::true };
    };
    my $report = sub {
        my (%opts) = @_;
        return {
            format_version  => 1,
            system          => $show->('system'),
            skipped         => \@skipped,
            wireless_radios => [
                { name => 'phy0', config_name => 'radio0', driver => 'ath10k_pci', device => '0000:01:00.0',
                  mac => '00:00:5E:00:53:A0', bands => '2g,5g', standards => 'a,b,g,n,ac', modes => 'station,ap,monitor',
                  country => 'US', disabled => JSON::false },
            ],
            wireless_interfaces => [
                { name => 'phy0-ap0', radio => 'phy0', mode => 'ap', mac => '00:00:5e:00:53:a0',
                  ssid => $opts{ssid} // 'Office Net', bssid => '00:00:5e:00:53:a0', frequency => 5180, channel => 36,
                  band => '5g', width => '80', txpower => 23, auth => 'psk,sae', wpa => '2,3', ciphers => 'ccmp',
                  hidden => JSON::false, bridge => 'br-lan', config_name => 'default_radio0', network => 'lan' },
                { name => 'phy1-sta0', radio => 'phy1', mode => 'station', mac => '00:00:5e:00:53:a1',
                  ssid => 'Uplink', bssid => '00:00:5e:00:53:b0', connected => JSON::true,
                  signal => $opts{signal} // -61, tx_bitrate => $opts{bitrate} // 144.4 },
            ],
            wireless_stations => $opts{stations} // [
                $client->( '00:00:5E:00:53:C1', -48.5, 866.7 ),
                $client->( '00:00:5e:00:53:c2', -77,   6 ),
            ],
            wireless_seen => [
                { bssid => '00:00:5e:00:53:b0', ssid => 'Uplink', hidden => JSON::false, frequency => 2437,
                  channel => 6, band => '2g', signal => -61, auth => 'sae', wpa => '3', ciphers => 'ccmp',
                  interface => 'phy1-sta0', associated => JSON::true, own => JSON::false },
                { bssid => '00:00:5e:00:53:b1', hidden => JSON::true, frequency => 2412, channel => 1,
                  band => '2g', signal => -88, auth => 'none', interface => 'phy1-sta0',
                  associated => JSON::false, own => JSON::false },
            ],
        };
    };

    $t->post_ok( '/api/v1/inventory' => \%web01_auth => json => $report->() )->status_is(200)
      ->json_is( '/changes/wireless_radios/added'     => 1 )
      ->json_is( '/changes/wireless_interfaces/added' => 2 )
      ->json_is( '/changes/wireless_stations/added'   => 2 )
      ->json_is( '/changes/wireless_seen/added'       => 2 );

    my ($radio) = @{ $show->('wireless_radios') };
    is_deeply(
        [ @{$radio}{qw(key mac bands standards modes disabled)} ],
        [ 'wireless_radios|phy0', '00:00:5e:00:53:a0', '2g,5g', 'a,ac,b,g,n', 'ap,monitor,station', 0 ],
        'a radio, keyed by name, its lists sorted'
    );
    my %interfaces = map { $_->{name} => $_ } @{ $show->('wireless_interfaces') };
    is_deeply(
        [ @{ $interfaces{'phy0-ap0'} }{qw(ssid auth wpa txpower network signal)} ],
        [ 'Office Net', 'psk,sae', '2,3', 23, 'lan', undef ],
        'a access point, its SSID as is'
    );
    is_deeply( [ @{ $interfaces{'phy1-sta0'} }{qw(connected signal tx_bitrate)} ],
        [ 1, -61, 144.4 ], 'a station, its signal negative and its bitrate with a fraction' );
    is_deeply(
        [ map { join( ' ', @{$_}{qw(key signal tx_bitrate)} ) } sort { $a->{key} cmp $b->{key} } @{ $show->('wireless_stations') } ],
        [ 'wireless_stations|phy0-ap0|00:00:5e:00:53:c1 -48.5 866.7', 'wireless_stations|phy0-ap0|00:00:5e:00:53:c2 -77 6' ],
        'clients keyed by interface and MAC'
    );
    my %seen = map { $_->{key} => $_ } @{ $show->('wireless_seen') };
    is_deeply( [ sort keys(%seen) ], [ 'wireless_seen|00:00:5e:00:53:b0', 'wireless_seen|00:00:5e:00:53:b1' ], 'seen keyed by BSSID' );
    is_deeply( [ @{ $seen{'wireless_seen|00:00:5e:00:53:b1'} }{qw(ssid hidden auth)} ], [ undef, 1, 'none' ], 'a hidden open network' );

    my $where_macs = sub {
        my (@where) = @_;
        return [ sort map { $_->{mac} } @{
            run_cmd( $root, 'inventory.list', { type => 'wireless_stations', instances => ['web-01'], where => \@where } )->{rows}
        } ];
    };
    is_deeply( $where_macs->('signal<-70'),     ['00:00:5e:00:53:c2'], 'where, a negative number compared' );
    is_deeply( $where_macs->('signal=-48.5'),   ['00:00:5e:00:53:c1'], 'where, a number with a fraction' );
    is_deeply( $where_macs->('tx_bitrate>100'), ['00:00:5e:00:53:c1'], 'where, a bitrate' );
    ok( !eval { $where_macs->('signal=strong'); 1 }, 'where, a number field refuses text' );

    foreach my $search (
        [ '00-00-5E-00-53-C1', 'wireless_stations',   'mac' ],
        [ 'Office Net',        'wireless_interfaces', 'ssid' ],
        [ '00:00:5e:00:53:b1', 'wireless_seen',       'bssid' ],
      )
    {
        my ( $value, $type, $field ) = @{$search};
        my @found = grep { $_->{type} eq $type } @{ run_cmd( $root, 'inventory.find', { value => $value } )->{rows} };
        is_deeply( [ map { @{ $_->{matched} } } @found ], [$field], "find $type by $field" );
    }

    # signals and bitrates drifting make no history, a SSID changing does
    my %history_before = map { $_ => $schema->resultset( 'InvAreaWireless' . $_ . 'sHistory' )->count } qw(Interface Station);
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => $report->(
            signal   => -70,
            bitrate  => 72.2,
            stations => [ $client->( '00:00:5e:00:53:c1', -50, 780 ), $client->( '00:00:5e:00:53:c2', -79, 12 ) ],
        )
    )->status_is(200);
    is( $schema->resultset('InvAreaWirelessInterfacesHistory')->count, $history_before{Interface},
        'a station\'s signal and bitrate make no history' );
    is( $schema->resultset('InvAreaWirelessStationsHistory')->count, $history_before{Station},
        'nor do a client\'s' );
    is( ( grep { $_->{name} eq 'phy1-sta0' } @{ $show->('wireless_interfaces') } )[0]{signal}, -70, 'but are stored' );
    $t->post_ok( '/api/v1/inventory' => \%web01_auth => json => $report->( ssid => 'Office' ) )->status_is(200);
    is( $schema->resultset('InvAreaWirelessInterfacesHistory')->count, $history_before{Interface} + 1,
        'a SSID changing does' );

    # gone again, so later tests see what they did before
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version      => 1,
            system              => $show->('system'),
            skipped             => \@skipped,
            wireless_radios     => [],
            wireless_interfaces => [],
            wireless_stations   => [],
            wireless_seen       => [],
        }
    )->status_is(200)
      ->json_is( '/changes/wireless_radios/removed'   => 1 )
      ->json_is( '/changes/wireless_stations/removed' => 2 );
}

# ARP and NDP entries
{
    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    my @skipped = (
        @hardware, 'packages', 'vulnerabilities', 'sysctls',
        'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
        'time_servers', 'boot', 'boot_settings', 'boot_environments',
        'firmware'
    );
    my @arp = (
        {
            interface => 'eth0',
            family    => 'inet',
            address   => '192.0.2.1',
            mac       => '00:00:5E:00:53:01',
            permanent => JSON::true,
            router    => JSON::false,
            state     => 'permanent',
        },
        {
            interface => 'eth0',
            family    => 'inet6',
            address   => 'FE80::1',
            mac       => '00:00:5e:00:53:01',
            permanent => JSON::false,
            router    => JSON::true,
            state     => 'stale',
        },
        {
            interface => 'eth0',
            family    => 'inet',
            address   => '192.0.2.50',
            mac       => undef,
            permanent => JSON::false,
            router    => JSON::false,
            state     => 'failed',
        },
    );
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $show->('system'),
            skipped        => \@skipped,
            arp            => \@arp,
        }
    )->status_is(200)->json_is( '/changes/arp/added' => 3 );

    my %by_key = map { $_->{key} => $_ } @{ $show->('arp') };
    is_deeply(
        [ sort( keys(%by_key) ) ],
        [ 'arp|eth0|inet6|fe80::1', 'arp|eth0|inet|192.0.2.1', 'arp|eth0|inet|192.0.2.50' ],
        'keyed by interface, family, and address, lower cased'
    );
    is_deeply(
        [ @{ $by_key{'arp|eth0|inet|192.0.2.1'} }{qw(mac permanent router)} ],
        [ '00:00:5e:00:53:01', 1, 0 ],
        'MAC lower cased, permanent'
    );
    is( $by_key{'arp|eth0|inet6|fe80::1'}{router}, 1,     'router' );
    is( $by_key{'arp|eth0|inet|192.0.2.50'}{mac},  undef, 'no MAC yet' );
    ok( !exists( $by_key{'arp|eth0|inet|192.0.2.1'}{state} ), 'state not kept' );

    foreach my $search (
        [ '00:00:5e:00:53:01', 'mac' ],
        [ '192.0.2.50',        'address' ],
      )
    {
        my ( $value, $field ) = @{$search};
        my @found = grep { $_->{type} eq 'arp' } @{
            run_cmd( $root, 'inventory.find', { value => $value } )->{rows}
        };
        ok( scalar(@found), "find arp by $field" );
        is_deeply( [ map { @{ $_->{matched} } } @found ], [ ($field) x scalar(@found) ], "only $field matched" );
    }

    # a MAC changing for the same address is a change, not a new row
    $arp[0]{mac} = '00:00:5e:00:53:02';
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $show->('system'),
            skipped        => \@skipped,
            arp            => \@arp,
        }
    )->status_is(200)->json_is( '/changes/arp/changed' => 1 )->json_is( '/changes/arp/added' => 0 );

    # gone again, so later tests see what they did before
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $show->('system'),
            skipped        => \@skipped,
            arp            => [],
        }
    )->status_is(200)->json_is( '/changes/arp/removed' => 3 );
}

# locate, who a IP or MAC is and who sees it, and find by ARP
{
    my $web01     = $schema->resultset('Instance')->find( { name => 'web-01' } );
    my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
    my %made;
    foreach my $name (qw(loc-owner loc-seer loc-seer2 loc-dhcp loc-host loc-ap)) {
        $made{$name} = $schema->resultset('Instance')->create(
            {
                name     => $name,
                slug_id  => $web01->slug_id,
                group_id => $web01->group_id,
                api_key  => substr( Digest::SHA::sha1_hex($name), 0, 40 )
            }
        );
    }
    my $switch_port = sub {
        my ( $interface, $port ) = @_;
        return { interface => $interface, protocol => 'lldp', chassis_id => '00:00:5e:00:53:f0',
            chassis_id_type => 'mac', system_name => 'core-sw9', port_id => $port };
    };
    my $arp = sub {
        my ( $address, $mac, $permanent ) = @_;
        return { interface => 'igb0', family => 'inet', address => $address, mac => $mac,
            permanent => $permanent ? JSON::true : JSON::false, router => JSON::false };
    };
    $inventory->apply(
        $made{'loc-owner'}->id,
        {
            format_version     => 1,
            system             => { os => 'linux', hostname => 'loc-owner' },
            network_interfaces => [ { name => 'eth0', mac => '00:00:5E:00:53:32' } ],
            ip_addresses       => [ { interface => 'eth0', address => '192.0.2.50', family => 'inet' } ],
            network_neighbors  => [ $switch_port->( 'eth0', 'Ethernet7' ) ],
        },
        'test'
    );
    # FreeBSD, so it lists its own address too
    $inventory->apply(
        $made{'loc-seer'}->id,
        {
            format_version     => 1,
            system             => { os => 'freebsd', hostname => 'loc-seer' },
            network_interfaces => [ { name => 'igb0', mac => '00:00:5e:00:53:10' } ],
            ip_addresses       => [ { interface => 'igb0', address => '192.0.2.10', family => 'inet' } ],
            network_neighbors  => [ $switch_port->( 'igb0', 'Ethernet1' ) ],
            arp                => [
                $arp->( '192.0.2.10', '00:00:5e:00:53:10', 1 ),
                $arp->( '192.0.2.50', '00:00:5e:00:53:32' ),
                $arp->( '192.0.2.99', '00:00:5e:00:53:63' ),
                $arp->( '192.0.2.77', '00:00:5e:00:53:77' ),
                $arp->( '192.0.2.150', '00:00:5e:00:53:70' ),
            ],
        },
        'test'
    );
    $inventory->apply(
        $made{'loc-seer2'}->id,
        {
            format_version => 1,
            system         => { os => 'linux', hostname => 'loc-seer2' },
            arp            => [ $arp->( '192.0.2.77', '00:00:5e:00:53:78' ) ],
        },
        'test'
    );
    $inventory->apply(
        $made{'loc-dhcp'}->id,
        {
            format_version => 1,
            system         => { os => 'linux', hostname => 'loc-dhcp' },
            dhcp_scopes    => [
                { daemon => 'kea', family => 'inet', subnet => '192.0.2.0/24', ranges => '192.0.2.100-192.0.2.200' }
            ],
            dhcp_reservations => [
                { daemon => 'kea', family => 'inet', mac => '00:00:5e:00:53:77', ip => '192.0.2.77', scope => '192.0.2.0/24' },
                { daemon => 'kea', family => 'inet', mac => '00-00-5E-00-53-AA', ip => '192.0.2.120', scope => '192.0.2.0/24' },
            ],
            dhcp_leases => [
                { daemon => 'kea', family => 'inet', ip => '192.0.2.50', mac => '00:00:5E:00:53:32',
                  hostname => 'loc-owner', scope => '192.0.2.0/24' },
                { daemon => 'kea', family => 'inet', ip => '192.0.2.120', mac => '00:00:5e:00:53:ab',
                  hostname => 'desk8', scope => '192.0.2.0/24' },
                { daemon => 'kea', family => 'inet', ip => '192.0.2.151', mac => '00:00:5e:00:53:70',
                  hostname => 'desk7', scope => '192.0.2.0/24' },
            ],
        },
        'test'
    );
    $inventory->apply(
        $made{'loc-host'}->id,
        {
            format_version   => 1,
            system           => { os => 'freebsd', hostname => 'loc-host' },
            oslvms           => [ { kind => 'jail', name => 'www', ip_addresses => '192.0.2.60' } ],
            virtual_machines => [ { kind => 'bhyve', name => 'gpu', mac_addresses => '00:00:5e:00:53:61' } ],
            # a bridge with the VM's tap and a physical uplink the owner is beyond
            network_interfaces => [ { name => 'igb1', kind => 'physical', mac => '00:00:5e:00:53:a1' } ],
            network_neighbors  => [ $switch_port->( 'igb1', 'Ethernet3' ) ],
            bridge_fdb         => [
                { bridge => 'bridge0', port => 'tap0', mac => '00:00:5E:00:53:61', permanent => JSON::false },
                { bridge => 'bridge0', port => 'igb1', mac => '00:00:5e:00:53:32', permanent => JSON::false },
            ],
        },
        'test'
    );

    # a access point the owner is a Wi-Fi client of, with a client no
    # instance is
    $inventory->apply(
        $made{'loc-ap'}->id,
        {
            format_version      => 1,
            system              => { os => 'linux', hostname => 'loc-ap' },
            wireless_interfaces => [ { name => 'phy0-ap0', mode => 'ap', ssid => 'Office', mac => '00:00:5e:00:53:a0' } ],
            wireless_stations   => [
                { interface => 'phy0-ap0', mac => '00:00:5e:00:53:32', signal => -52 },
                { interface => 'phy0-ap0', mac => '00:00:5e:00:53:c9', signal => -80.5 },
            ],
        },
        'test'
    );

    my $locate = sub { return run_cmd( $root, 'inventory.locate', { value => $_[0] } ) };
    my $roles  = sub {
        my ($found) = @_;
        return [ map { join( ' ', map { $_ // '-' } @{$_}{qw(role full_name interface address mac detail)} ) }
              @{ $found->{rows} } ];
    };

    my $by_ip = $locate->('192.0.2.50');
    is_deeply(
        $roles->($by_ip),
        [
            'owner www:web:loc-owner eth0 192.0.2.50 00:00:5e:00:53:32 ip_addresses,network_interfaces',
            'dhcp www:web:loc-dhcp - 192.0.2.50 00:00:5e:00:53:32 kea lease loc-owner 192.0.2.0/24',
            'seen_by www:web:loc-seer igb0 192.0.2.50 00:00:5e:00:53:32 -',
            'bridge_port www:web:loc-host igb1 - 00:00:5e:00:53:32 on bridge0, physical port',
            'wifi_client www:web:loc-ap phy0-ap0 - 00:00:5e:00:53:32 ssid Office, signal -52 dBm',
            'owner_port www:web:loc-owner eth0 - - core-sw9 Ethernet7',
            'seer_port www:web:loc-host igb1 - - core-sw9 Ethernet3',
            'seer_port www:web:loc-seer igb0 - - core-sw9 Ethernet1',
        ],
        'locate a IP, its owner, lease, seer, the bridge port it is beyond, the access point it is joined to, and the switch ports'
    );
    is_deeply( [ @{$by_ip}{qw(kind unmanaged)}, $by_ip->{macs}, $by_ip->{conflicts} ],
        [ 'ip', 0, ['00:00:5e:00:53:32'], [] ], 'its MAC from ARP, managed, no conflict' );
    ok( defined( ( grep { $_->{role} eq 'seen_by' } @{ $by_ip->{rows} } )[0]{last_seen} ), 'when it was seen' );

    is_deeply( $roles->( $locate->('0000.5E00.5332') ), $roles->($by_ip), 'the same from its MAC, Cisco style' );
    is( $locate->('00-00-5e-00-53-32')->{kind}, 'mac', 'a Windows style MAC' );

    my $own = $locate->('192.0.2.10');
    is_deeply(
        [ map { $_->{role} } @{ $own->{rows} } ],
        [ 'owner', 'owner_port' ],
        'a host\'s ARP entry for its own address left out'
    );

    my $stranger = $locate->('192.0.2.99');
    is( $stranger->{unmanaged}, 1, 'something no instance is' );
    is_deeply( $roles->($stranger), [
            'seen_by www:web:loc-seer igb0 192.0.2.99 00:00:5e:00:53:63 -',
            'seer_port www:web:loc-seer igb0 - - core-sw9 Ethernet1',
        ], 'only seen' );

    is_deeply(
        $locate->('192.0.2.77')->{conflicts},
        [ { address => '192.0.2.77', macs => [ '00:00:5e:00:53:77', '00:00:5e:00:53:78' ] } ],
        'two MACs for one address'
    );

    my $jail = $locate->('192.0.2.60');
    is_deeply( [ $jail->{unmanaged}, @{ $roles->($jail) } ],
        [ 0, 'guest www:web:loc-host - 192.0.2.60 - oslvm jail/www' ], 'a jail by its address' );
    is_deeply(
        $roles->( $locate->('00:00:5E:00:53:61') ),
        [
            'guest www:web:loc-host - - 00:00:5e:00:53:61 vm bhyve/gpu',
            'bridge_port www:web:loc-host tap0 - 00:00:5e:00:53:61 on bridge0, vm bhyve/gpu',
        ],
        'a VM by its MAC, and the tap it is behind'
    );
    is_deeply(
        [ map { $_->{key} } @{ run_cmd( $root, 'inventory.show', { name => 'www:web:loc-host', type => 'bridge_fdb' } )->{bridge_fdb} } ],
        [ 'bridge_fdb|bridge0||00:00:5e:00:53:32', 'bridge_fdb|bridge0||00:00:5e:00:53:61' ],
        'bridge entries keyed by bridge, VLAN, and MAC, the MAC cleaned'
    );

    ok( !eval { $locate->('not-an-address'); 1 }, 'neither a IP nor a MAC' );

    # what no instance is, seen by the loc- instances
    my $unmanaged = run_cmd( $root, 'inventory.unmanaged', { instances => ['loc-*'] } )->{rows};
    is_deeply(
        [
            map {
                join( ' ',
                    $_->{mac}, $_->{addresses} // '-', $_->{dhcp} // '-',
                    join( ',', map { $_->{full_name} . '/' . $_->{interface} . '/' . $_->{via} } @{ $_->{seen} } ) )
            } @{$unmanaged}
        ],
        [
            '00:00:5e:00:53:63 192.0.2.99 - www:web:loc-seer/igb0/arp',
            '00:00:5e:00:53:70 192.0.2.150 kea desk7 www:web:loc-seer/igb0/arp',
            '00:00:5e:00:53:77 192.0.2.77 - www:web:loc-seer/igb0/arp',
            '00:00:5e:00:53:78 192.0.2.77 - www:web:loc-seer2/igb0/arp',
            '00:00:5e:00:53:c9 - - www:web:loc-ap/phy0-ap0/wireless_stations',
        ],
        'unmanaged, less the owner, the VM, and a host\'s own address, with a lease\'s hostname'
    );
    ok( defined( $unmanaged->[0]{first_seen} ) && defined( $unmanaged->[0]{last_seen} ), 'when first and last seen' );
    is_deeply( run_cmd( $root, 'inventory.unmanaged', { instances => ['loc-owner'] } )->{rows},
        [], 'only the tables of the instances matched' );

    # DHCP servers against what is seen
    is_deeply(
        [
            map { join( ' ', @{$_}{qw(check full_name address mac)}, $_->{expected_mac} // '-', $_->{scope} // '-',
                    join( ',', map { $_->{full_name} } @{ $_->{seen} } ) ) }
              @{ run_cmd( $root, 'inventory.dhcp_check', { instances => ['loc-*'] } )->{rows} }
        ],
        [
            'reservation_leased www:web:loc-dhcp 192.0.2.120 00:00:5e:00:53:ab 00:00:5e:00:53:aa 192.0.2.0/24 ',
            'reservation_mac www:web:loc-dhcp 192.0.2.77 00:00:5e:00:53:78 00:00:5e:00:53:77 192.0.2.0/24 www:web:loc-seer2',
            'static_in_pool www:web:loc-dhcp 192.0.2.150 00:00:5e:00:53:70 - 192.0.2.0/24 www:web:loc-seer',
        ],
        'a reservation seen and leased with another MAC, and a address taken by hand inside the pool'
    );

    # find, MACs in other forms, and a host's own ARP entries left out
    my $find = sub {
        my ($value) = @_;
        return [ sort map { $_->{full_name} . ' ' . $_->{type} }
              @{ run_cmd( $root, 'inventory.find', { value => $value } )->{rows} } ];
    };
    is_deeply(
        $find->('00-00-5E-00-53-32'),
        [
            'www:web:loc-ap wireless_stations',
            'www:web:loc-dhcp dhcp_leases',
            'www:web:loc-host bridge_fdb',
            'www:web:loc-owner network_interfaces',
            'www:web:loc-seer arp'
        ],
        'find a MAC written with dashes'
    );
    is_deeply( $find->('0000.5e00.5332'), $find->('00-00-5E-00-53-32'), 'and with dots' );
    is_deeply( [ grep { /:loc-/ } @{ $find->('192.0.2.10') } ],
        ['www:web:loc-seer ip_addresses'], 'a host\'s own ARP entry not found' );

    $_->delete foreach ( values(%made) );
}

# boot_config, the boot var against the boot inventory
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [
                @hardware, 'packages', 'vulnerabilities', 'sysctls',
                'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users'
            ],
            boot => [
                {
                    firmware      => 'uefi',
                    loader        => 'grub',
                    kernel_params => 'root=UUID=x ro quiet'
                }
            ],
            boot_settings => [
                {
                    source => '/etc/default/grub',
                    name   => 'GRUB_CMDLINE_LINUX_DEFAULT',
                    value  => 'quiet mitigations=off'
                },
                {
                    source => '/etc/default/grub',
                    name   => 'GRUB_TIMEOUT',
                    value  => '5'
                },
            ],
        }
    )->status_is(200);

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            boot => {
                kernel_params => { set => { mitigations => 'off' }, flags => ['quiet'] },
                grub          => { GRUB_TIMEOUT => '3' },
            }
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        {
            map { $_->{kind} . '/' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\Aboot_/ } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            'boot_param/mitigations' => 'pending',
            'boot_param/quiet'       => 'ok',
            'boot_grub/GRUB_TIMEOUT' => 'drift',
        },
        'cmdb.drift boot, pending until a reboot'
    );
    ok(
        defined(
            run_cmd(
                $root,
                'job.create',
                {
                    job_type          => 'boot_config',
                    instance_targets  => ['web-01'],
                    allow_boot_params => 1,
                    dry_run           => 1
                }
            )
        ),
        'boot_config job'
    );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# time_config, the time var against the time inventory, and refused where
# the services var sets a time daemon too
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [
                @hardware, 'packages', 'vulnerabilities', 'sysctls',
                'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users',
                'boot', 'boot_settings', 'boot_environments'
            ],
            time => [
                {
                    timezone  => 'America/Chicago',
                    rtc_local => JSON::false(),
                    daemon    => 'chrony',
                    others    => ''
                }
            ],
            time_servers => [
                {
                    name       => '2.debian.pool.ntp.org',
                    kind       => 'pool',
                    configured => JSON::true(),
                    in_use     => JSON::true(),
                    selected   => JSON::true()
                }
            ],
        }
    )->status_is(200);

    $dn->config->{cmdb_dir} = $cmdb_dir;
    my %time_vars = (
        %web01_vars,
        time => {
            timezone => 'UTC',
            daemon   => 'chrony',
            pools    => ['pool.example.com']
        },
        services => { state => { chronyd => 'enabled_started' } },
    );
    $write_system->( 'web-01', \%time_vars );
    my $synced = run_cmd( $root, 'cmdb.sync', {} );
    my ($invalid) = grep { $_->{system} =~ /web-01/ } @{ $synced->{invalid_time} };
    like(
        $invalid->{error},
        qr/time daemon is chrony, but services also sets chronyd, set it in one of them/,
        'sync lists the conflict'
    );
    foreach my $job (
        { job_type => 'time_config' },
        { job_type => 'ensure', job_details => { order => [ 'services', 'time' ] } }
      )
    {
        ok(
            !eval {
                run_cmd(
                    $root,
                    'job.create',
                    {
                        %{$job},
                        instance_targets => ['web-01'],
                        dry_run          => 1
                    }
                );
                1;
            },
            $job->{job_type} . ' dry run refused on the conflict'
        );
        like(
            $EVAL_ERROR,
            qr/web-01: time daemon is chrony, but services also sets chronyd, set it in one of them/,
            $job->{job_type} . ' dry run says which and why'
        );
    } ## end foreach my $job ( { job_type => 'time_config' }...)
    my ($drift_row) = grep { $_->{kind} =~ /\Atime_/ } @{
        run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows}
    };
    is( $drift_row->{status}, 'unknown', 'drift unknown on the conflict' );
    like( $drift_row->{why}, qr/services also sets chronyd/, 'drift says why' );

    delete( $time_vars{services} );
    $write_system->( 'web-01', \%time_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    is_deeply(
        {
            map { $_->{kind} . '/' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\Atime_/ } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            'time_zone/timezone'                => 'drift',
            'time_daemon/daemon'                => 'ok',
            'time_server/pool.example.com'      => 'drift',
            'time_server/2.debian.pool.ntp.org' => 'drift',
        },
        'cmdb.drift time'
    );
    ok(
        defined(
            run_cmd(
                $root,
                'job.create',
                {
                    job_type            => 'time_config',
                    instance_targets    => ['web-01'],
                    allow_daemon_change => 1,
                    dry_run             => 1
                }
            )
        ),
        'time_config job once fixed'
    );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# shares, the inventory and the shares var against it
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my $shares_push = sub {
        my (%sections) = @_;
        return $t->post_ok(
            '/api/v1/inventory' => \%web01_auth => json => {
                format_version => 1,
                system         => $current,
                skipped        => [
                    @hardware, 'packages', 'vulnerabilities', 'sysctls',
                    'kernel_modules', 'bmc', 'bmc_lan', 'bmc_users', 'time',
                    'time_servers', 'boot', 'boot_settings', 'boot_environments'
                ],
                %sections,
            }
        )->status_is(200);
    };
    my %shares = (
        shares => [
            { protocol => 'nfs', name => '/usr', path => '/usr', source => '/etc/exports', filesystem => '/usr', raw => { options => {} } },
            { protocol => 'nfs', name => '/usr/local', path => '/usr/local', source => '/etc/exports', filesystem => '/usr', raw => { options => {} } },
            {
                protocol  => 'smb',
                name      => 'data',
                path      => '/srv/data',
                source    => 'testparm',
                read_only => JSON::false(),
                guest_ok  => JSON::false(),
                comment   => '',
                raw       => { options => { path => '/srv/data', 'read only' => 'No' } }
            },
        ],
        share_clients => [
            { protocol => 'nfs', name => '/usr', client => 'friends', kind => 'host', options => 'maproot=0:10', exported_with => '/usr/local', source => '/etc/exports:2' },
            { protocol => 'nfs', name => '/usr', client => '*', kind => 'any', options => 'ro,mapall=nobody', exported_with => '', source => '/etc/exports:4' },
            { protocol => 'nfs', name => '/usr/local', client => 'friends', kind => 'host', options => 'maproot=0:10', exported_with => '/usr', source => '/etc/exports:2' },
        ],
        share_settings => [ { protocol => 'smb', name => 'workgroup', value => 'HOME' } ],
    );
    $shares_push->(%shares)
      ->json_is( '/changes/shares/added'         => 3 )
      ->json_is( '/changes/share_clients/added'  => 3 )
      ->json_is( '/changes/share_settings/added' => 1 );
    my $clients = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'share_clients' } )->{share_clients};
    is_deeply(
        { map { $_->{key} => [ $_->{options}, $_->{exported_with} ] } @{$clients} },
        {
            'share_clients|nfs|/usr|friends'       => [ 'maproot=0:10',     '/usr/local' ],
            'share_clients|nfs|/usr|*'             => [ 'ro,mapall=nobody', '' ],
            'share_clients|nfs|/usr/local|friends' => [ 'maproot=0:10',     '/usr' ],
        },
        'share_clients keyed by protocol, path, and client'
    );
    my $data = ( grep { $_->{name} eq 'data' } @{ run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'shares' } )->{shares} } )[0];
    is_deeply( [ @{$data}{qw(key read_only comment)}, $data->{raw}{options}{'read only'} ],
        [ 'shares|smb|data', 0, '', 'No' ], 'shares stored, options in raw' );
    is_deeply(
        run_cmd( $root, 'inventory.find', { value => 'FRIENDS' } )->{rows}[0]{matched},
        ['client'],
        'clients found via find'
    );

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            shares => {
                nfs => { '/usr' => { clients => { friends => ['maproot=0:10'], '*' => ['ro'] } } },
                smb => { data => { path => '/srv/data', options => { 'read only' => JSON::false() } } },
                smb_global => { workgroup => 'HOME' },
            }
        }
    );
    my $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $sync->{invalid_shares}, [], 'shares var valid' );
    is_deeply(
        {
            map { $_->{kind} . '/' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\Ashare_/ } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            'share_client//usr friends'    => 'ok',
            'share_client//usr *'          => 'drift',
            'share_smb/data'               => 'ok',
            'share_smb/data read only'     => 'ok',
            'share_smb_global/workgroup'   => 'ok',
        },
        'cmdb.drift shares'
    );
    ok(
        defined(
            run_cmd(
                $root,
                'job.create',
                { job_type => 'share_config', instance_targets => ['web-01'], dry_run => 1 }
            )
        ),
        'share_config job'
    );

    # logging, what the agent's drop-ins say against the logging var
    $shares_push->(
        logging => [
            {
                syslog_daemon => 'rsyslog',
                rotator       => 'logrotate',
                managed       => {
                    remote        => [ { host => 'log1.example.com', port => 514, protocol => 'udp', select => '*.*' } ],
                    remote_intact => JSON::true(),
                },
                journald => { SystemMaxUse => '1G' },
            }
        ],
    )->json_is( '/changes/logging/added' => 1 );
    is_deeply(
        run_cmd( $root, 'inventory.show', { name => 'www:web:web-01', type => 'logging' } )->{logging}[0]{managed}{remote}[0]{host},
        'log1.example.com', 'logging stored with its structure'
    );
    $write_system->(
        'web-01',
        {
            %web01_vars,
            logging => { remote => [ { host => 'log1.example.com' } ], journald => { SystemMaxUse => '2G' } },
            services => { state => { rsyslog => 'disabled_stopped' } },
        }
    );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    like( $sync->{invalid_logging}[0]{error}, qr/services stops or disables rsyslog/, 'a conflict with services listed' );
    my @conflict_rows =
      grep { $_->{kind} =~ /\Alogging_/ } @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} };
    is_deeply( [ map { $_->{status} } @conflict_rows ], ['unknown'], 'cmdb.drift gives one unknown logging row for the conflict' );
    like( $conflict_rows[0]{why}, qr/services stops or disables rsyslog/, 'saying why' );
    $write_system->( 'web-01', { %web01_vars, services => { state => { nginx => 'running' } } } );
    run_cmd( $root, 'cmdb.sync', {} );
    my @services_rows =
      grep { $_->{kind} eq 'service' } @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} };
    is_deeply( [ map { $_->{status} } @services_rows ], ['unknown'], 'cmdb.drift gives one unknown row for a services var not valid' );
    like( $services_rows[0]{why}, qr/the services var is not valid, state of nginx/, 'saying why' );
    $write_system->(
        'web-01',
        { %web01_vars, logging => { remote => [ { host => 'log1.example.com' } ], journald => { SystemMaxUse => '2G' } } }
    );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $sync->{invalid_logging}, [], 'logging var valid' );
    is_deeply(
        {
            map { $_->{kind} . '/' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\Alogging_/ } @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} }
        },
        { 'logging_remote/udp://log1.example.com:514' => 'ok', 'logging_journald/SystemMaxUse' => 'drift' },
        'cmdb.drift logging'
    );
    is_deeply(
        run_cmd( $root, 'cmdb.capture', { instances => ['web-01'], areas => ['logging'] } )->{vars},
        { logging => { remote => [ { host => 'log1.example.com', port => 514, protocol => 'udp', select => '*.*' } ] } },
        'cmdb.capture logging'
    );
    ok( defined( run_cmd( $root, 'job.create', { job_type => 'logging_config', instance_targets => ['web-01'], dry_run => 1 } ) ),
        'logging_config job' );

    # the dhcp_server var, against the DHCP scopes and reservations
    $shares_push->(
        dhcp_scopes => [
            { daemon => 'kea', family => 'inet', subnet => '192.0.2.0/24', ranges => '192.0.2.100-192.0.2.200',
              routers => '192.0.2.1', lease_time => 4000, source => '/etc/kea/kea-dhcp4.conf' },
        ],
        dhcp_reservations => [
            { daemon => 'kea', family => 'inet', name => 'printer', mac => '52:54:00:aa:bb:20', ip => '192.0.2.20' },
        ],
    );
    $write_system->( 'web-01', { %web01_vars, dhcp_server => { daemon => 'kea', scopes => { '192.0.2.1/24' => {} } } } );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    like( $sync->{invalid_dhcp_server}[0]{error}, qr/192\.0\.2\.0\/24 perhaps/, 'a dhcp_server var that is not valid listed' );
    $write_system->(
        'web-01',
        {
            %web01_vars,
            dhcp_server => {
                daemon       => 'kea',
                scopes       => { '192.0.2.0/24' => { ranges => ['192.0.2.100-192.0.2.200'], routers => ['192.0.2.9'] } },
                reservations => { printer => { mac => '52:54:00:AA:BB:20', ip => '192.0.2.20' } },
            }
        }
    );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $sync->{invalid_dhcp_server}, [], 'dhcp_server var valid' );
    is_deeply(
        {
            map { $_->{kind} . '/' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\Adhcp_/ } @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} }
        },
        { 'dhcp_scope/192.0.2.0/24' => 'drift', 'dhcp_reservation/printer' => 'ok' },
        'cmdb.drift dhcp_server'
    );
    ok( defined( run_cmd( $root, 'job.create', { job_type => 'dhcp_server_config', instance_targets => ['web-01'], dry_run => 1 } ) ),
        'dhcp_server_config job' );
    $write_system->(
        'web-01',
        { %web01_vars, logging => { remote => [ { host => 'log1.example.com' } ], journald => { SystemMaxUse => '2G' } } }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    $shares_push->( dhcp_scopes => [], dhcp_reservations => [] )->json_is( '/changes/dhcp_scopes/removed' => 1 );

    # the locale, the host's and a jail's, against the locale var
    $shares_push->(
        locale => [
            {
                lang   => 'en_US.UTF-8',
                vars   => { LANG => 'en_US.UTF-8', LC_TIME => 'C' },
                source => '/etc/default/locale'
            }
        ],
        locales => [
            map { { name => $_ } } qw(C C.UTF-8 POSIX en_US.UTF-8 fr_FR.UTF-8)
        ],
        oslvm_locale => [
            {
                oslvm  => 'jail/www',
                lang   => 'C.UTF-8',
                vars   => { LANG => 'C.UTF-8' },
                source => '/etc/login.conf'
            },
            {
                oslvm  => 'jail/build',
                lang   => 'C',
                vars   => { LANG => 'C' },
                source => '/etc/login.conf'
            },
        ],
        oslvm_locales => [
            map { { oslvm => 'jail/www', name => $_ } }
              qw(C POSIX C.UTF-8 en_US.UTF-8)
        ],
      )
      ->json_is( '/changes/locale/added'        => 1 )
      ->json_is( '/changes/locales/added'       => 5 )
      ->json_is( '/changes/oslvm_locale/added'  => 2 )
      ->json_is( '/changes/oslvm_locales/added' => 4 );
    is_deeply(
        run_cmd(
            $root, 'inventory.show',
            { name => 'www:web:web-01', type => 'locale' }
        )->{locale}[0]{vars},
        { LANG => 'en_US.UTF-8', LC_TIME => 'C' },
        'locale stored, its vars a hash'
    );
    $write_system->(
        'web-01', { %web01_vars, locale => { default => { LC_ALL => 'C' } } }
    );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    like(
        $sync->{invalid_locale}[0]{error},
        qr/can not set LC_ALL/,
        'invalid locale listed'
    );
    $write_system->(
        'web-01',
        {
            %web01_vars,
            locale => {
                default       => { LANG => 'en_US.UTF-8' },
                available     => [ 'en_US.UTF-8', 'de_DE.UTF-8' ],
                remove        => ['fr_FR.UTF-8'],
                exclude_jails => ['build'],
            }
        }
    );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $sync->{invalid_locale}, [], 'locale var valid' );
    is_deeply(
        {
            map  { $_->{kind} . '/' . $_->{name} => $_->{status} }
            grep { $_->{kind} =~ /\Alocale_/ } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
            }
        },
        {
            'locale_default/LANG'                   => 'ok',
            'locale_default/LC_TIME'                => 'drift',
            'locale_available/en_US.UTF-8'          => 'ok',
            'locale_available/de_DE.UTF-8'          => 'drift',
            'locale_available/fr_FR.UTF-8'          => 'drift',
            'locale_default/jail/www|LANG'          => 'drift',
            'locale_available/jail/www|en_US.UTF-8' => 'ok',
            'locale_available/jail/www|de_DE.UTF-8' => 'drift',
            'locale_available/jail/www|fr_FR.UTF-8' => 'ok',
        },
        'cmdb.drift locale, the host and a jail, build excluded'
    );
    my $locale_job = run_cmd(
        $root,
        'job.create',
        {
            job_type         => 'locale_config',
            instance_targets => ['web-01'],
            dry_run          => 1
        }
    );
    ok( defined($locale_job), 'locale_config job' );

    $write_system->( 'web-01', { %web01_vars, shares => { nfs => { srv => {} } } } );
    $sync = run_cmd( $root, 'cmdb.sync', {} );
    like( $sync->{invalid_shares}[0]{error}, qr/nfs path "srv" is not a absolute path/, 'invalid shares listed' );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# repo drift, the repos var against the inventory's repos
{
    $oslvm_push->(
        repos => [
            {
                name    => 'debian',
                url     => 'https://deb.debian.org/debian',
                enabled => 0,
                signed  => 1
            },
            {
                name    => 'vendor',
                url     => 'https://vendor.example.com/apt/',
                enabled => 1,
                signed  => 1,
                managed => 1
            },
        ],
        oslvm_repos => [
            {
                oslvm   => 'jail/www',
                name    => 'FreeBSD',
                url     => 'pkg+https://pkg.FreeBSD.org/x',
                enabled => 1,
                signed  => 1
            }
        ],
    );
    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            repos => {
                repos => {
                    debian => { state => 'enabled' },
                    vendor => { url   => 'https://vendor.example.com/apt' },
                    extra  => { url   => 'https://extra.example.com/apt' },
                    old    => { state => 'absent' },
                },
                jails =>
                  { www => { repos => { FreeBSD => { state => 'disabled' } } } },
            }
        }
    );
    my $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( $sync->{invalid_repos}, [], 'repos var valid' );
    is_deeply(
        {
            map { $_->{name} => [ $_->{status}, $_->{why} ] }
              grep { $_->{kind} eq 'repo' } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            debian             => [ 'drift', 'disabled' ],
            vendor             => [ 'ok',    undef ],
            extra              => [ 'drift', 'not present' ],
            old                => [ 'ok',    undef ],
            'jail/www|FreeBSD' => [ 'drift', 'enabled' ],
        },
        'cmdb.drift repos, on the host and in jails'
    );

    # handed out at pickup as repos.json
    my $repo_job = run_cmd(
        $root,
        'job.create',
        {
            job_type         => 'repo_config',
            instance_targets => ['web-01'],
            job_details      => { allow_remove => 1 }
        }
    );
    my $repo_task = $repo_job->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$repo_task/pickup" => \%web01_auth )
      ->status_is(200)
      ->json_is( '/job_type'                  => 'repo_config' )
      ->json_is( '/job_details/allow_remove' => JSON::true() );
    is_deeply(
        JSON->new->decode(
            MIME::Base64::decode_base64(
                $t->tx->res->json->{job_details}{files}{'config.json'}
            )
        )->{repos}{debian},
        { state => 'enabled' },
        'config.json handed out'
    );
    is(
        JSON->new->decode(
            MIME::Base64::decode_base64(
                $t->tx->res->json->{job_details}{files}{'config.json'}
            )
        )->{allow_remove},
        JSON::true(),
        'with the flag in it'
    );
    is(
        run_cmd( $root, 'job.cmdb', { id => $repo_job->{row}{id} } )->{rows}[0]{files}{'config.json'},
        $t->tx->res->json->{job_details}{files}{'config.json'},
        'job.cmdb shows what was handed out, flags and all'
    );
    $t->post_ok( "/api/v1/task/$repo_task/finish" => \%web01_auth => form =>
          { state => 'ok', exit => 0, changed => 2 } )->status_is(400)
      ->json_like( '/error' => qr/"changed" must be 0 or 1/ );
    $t->post_ok( "/api/v1/task/$repo_task/finish" => \%web01_auth => form =>
          { state => 'ok', exit => 0, changed => 1 } )->status_is(200);
    ok( $schema->resultset('Task')->find($repo_task)->changed, 'changed kept' );

    # verified against the inventory sent after it
    is( $schema->resultset('Task')->find($repo_task)->verify,
        'pending', 'a config task waits to be verified' );
    my $db = $dn->pg->db;
    my $set_collected = sub {
        $db->query(
q{UPDATE invarea_system SET collected_at = now() + make_interval( secs => ? )
                WHERE instance_id = ( SELECT id FROM instances WHERE name = 'web-01' )},
            $_[0]
        );
    };
    $set_collected->(-86400);
    $daemon->verify_tasks;
    is( $schema->resultset('Task')->find($repo_task)->verify,
        'pending', 'still waiting without newer inventory' );
    $set_collected->(60);
    my @repo_drift = grep { $_->{kind} eq 'repo' && $_->{status} !~ /\A(?:ok|pending)\z/ }
      @{ run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )->{rows} };
    is( $daemon->verify_tasks, 1, 'one task verified' );
    my $verified = $schema->resultset('Task')->find($repo_task);
    is(
        $verified->verify,
        ( grep { $_->{status} eq 'drift' } @repo_drift ) ? 'drifted' : @repo_drift ? 'unknown' : 'verified',
        'verified by the repos drift'
    );
    is( scalar( @{ $verified->verify_detail } ), scalar(@repo_drift), 'the rows not ok kept' );
    ok( defined( $verified->verify_time ), 'when' );

    # only the instances drifted
    my $drifted_job = run_cmd( $root, 'job.create',
        { job_type => 'repo_config', instance_targets => ['web-01'], drifted => 1, job_details => { dry_run => 1 } } );
    is( scalar( @{ $drifted_job->{tasks} } ), @repo_drift ? 1 : 0, 'drifted keeps web-01 only if its repos drift' );
    ok( $schema->resultset('Job')->find( $drifted_job->{row}{id} )->drifted, 'the job records it' );
    $db->query(
        q{UPDATE cmdb_systems SET vars = jsonb_set( vars, '{repos}', '{"repos":{}}' )
            WHERE instance_id = ( SELECT id FROM instances WHERE name = 'web-01' )}
    );
    is( scalar( @{ run_cmd( $root, 'job.create',
        { job_type => 'repo_config', instance_targets => ['web-01'], drifted => 1, dry_run => 1 } )->{targets} // [] } ),
        0, 'nothing wanted, nothing drifted, no target' );
    run_cmd( $root, 'cmdb.sync', {} );
    ok( !eval { run_cmd( $root, 'job.create',
        { job_type => 'shell', instance_targets => ['web-01'], job_details => { run => 'true' }, drifted => 1 } ); 1 },
        'drifted needs a config job' );
    like( $EVAL_ERROR, qr/"drifted" needs a config job type/, 'saying so' );

    # no inventory in time is unknown, and dry runs are not checked
    my $late_job = run_cmd( $root, 'job.create',
        { job_type => 'repo_config', instance_targets => ['web-01'] } );
    my $late_task = $late_job->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$late_task/pickup" => \%web01_auth )->status_is(200);
    $t->post_ok( "/api/v1/task/$late_task/finish" => \%web01_auth => form =>
          { state => 'ok', exit => 0 } )->status_is(200);
    $set_collected->(-86400);
    $db->query( q{UPDATE tasks SET notify_time = now() - interval '2 hours' WHERE id = ?}, $late_task );
    $daemon->verify_tasks;
    my $late = $schema->resultset('Task')->find($late_task);
    is_deeply(
        [ $late->verify, $late->verify_detail->[0]{why} ],
        [ 'unknown', 'no inventory came after it' ],
        'unknown when no inventory comes in time'
    );
    my $dry_job = run_cmd( $root, 'job.create',
        { job_type => 'repo_config', instance_targets => ['web-01'], job_details => { dry_run => 1 } } );
    my $dry_task = $dry_job->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$dry_task/pickup" => \%web01_auth )->status_is(200);
    $t->post_ok( "/api/v1/task/$dry_task/finish" => \%web01_auth => form =>
          { state => 'ok', exit => 0 } )->status_is(200);
    is( $schema->resultset('Task')->find($dry_task)->verify, undef, 'a dry run is not verified' );
    ok(
        !eval {
            run_cmd( $root, 'job.create',
                { job_type => 'shell', instance_targets => ['web-01'], job_details => { run => 'true' }, verify_gate => 1 } );
            1;
        },
        'verify_gate needs a config job'
    );
    like( $EVAL_ERROR, qr/"verify_gate" needs a config job type/, 'saying so' );

    # the gate holds a stage while pending, and halts on a drifted canary
    my $gated = run_cmd(
        $root,
        'job.create',
        {
            job_type           => 'repo_config',
            instance_targets   => [ 'web-01', 'web-02' ],
            canary             => ['www:web:web-01'],
            verify_gate        => 1,
            allow_missing_cmdb => 1,
        }
    );
    my ($canary) = grep { $_->{stage} == 0 } @{ $gated->{tasks} };
    $t->post_ok( "/api/v1/task/$canary->{id}/pickup" => \%web01_auth )->status_is(200);
    $t->post_ok( "/api/v1/task/$canary->{id}/finish" => \%web01_auth => form =>
          { state => 'ok', exit => 0 } )->status_is(200);
    $jobs->advance_stages;
    is( $schema->resultset('Job')->find( $gated->{row}{id} )->stage, 0, 'held while the canary is not verified' );
    $db->query( q{UPDATE tasks SET verify = 'drifted' WHERE id = ?}, $canary->{id} );
    $jobs->advance_stages;
    ok( $schema->resultset('Job')->find( $gated->{row}{id} )->halted, 'a drifted canary halts it' );
    run_cmd( $root, 'job.cancel', { id => $gated->{row}{id} } );
    $set_collected->(0);

    # a bad var is reported by sync, and its tasks are not handed out
    $write_system->(
        'web-01',
        { %web01_vars, repos => { repos => { debian => { state => 'off' } } } }
    );
    is( run_cmd( $root, 'cmdb.sync', {} )->{invalid_repos}[0]{system},
        'www:web:web-01', 'invalid repos reported' );
    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# multi jobs, their permissions, and how each step went
{
    my %multi = (
        job_type         => 'multi',
        instance_targets => ['web-01'],
        job_details      => {
            steps => [
                {
                    name     => 'check',
                    job_type => 'shell',
                    details  => { run => 'true' }
                },
                {
                    name     => 'install',
                    job_type => 'package',
                    details  => { action => 'install', packages => ['tmux'] },
                    when     => 'changed:check',
                },
            ],
            on_failure => 'continue',
        },
    );
    my $multi_shell =
      run_cmd( $root, 'acl.create',
        { permission => 'job.create.shell', nss_users => ['jdoe'] } );
    my $multi_acl =
      run_cmd( $root, 'acl.create',
        { permission => 'job.create.multi', nss_users => ['jdoe'] } );
    ok( !eval { run_cmd( $ops, 'job.create', \%multi ); 1 },
        'multi needs each step\'s permission' );
    like( $EVAL_ERROR, qr/job\.create\.package\.install/, 'saying which' );
    run_cmd( $root, 'acl.delete', { id => $multi_acl->{row}{id} } );
    run_cmd( $root, 'acl.delete', { id => $multi_shell->{row}{id} } );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.create',
                {
                    %multi,
                    job_details => {
                        steps => [
                            { name => 'x', job_type => 'multi', details => {} }
                        ]
                    }
                }
            );
            1;
        },
        'multi can not nest'
    );

    my $multi_job  = run_cmd( $root, 'job.create', \%multi );
    my $multi_task = $multi_job->{tasks}[0]{id};
    is( $multi_job->{row}{job_details}{steps}[1]{when},
        'changed:check', 'steps stored' );
    $t->post_ok( "/api/v1/task/$multi_task/pickup" => \%web01_auth )
      ->status_is(200)
      ->json_is( '/job_type'                        => 'multi' )
      ->json_is( '/job_details/steps/1/job_type'    => 'package' );
    my @step_results = (
        {
            name       => 'check',
            job_type   => 'shell',
            state      => 'ok',
            exit       => 0,
            changed    => JSON::true(),
            start_time => time - 2,
            end_time   => time - 1
        },
        {
            name     => 'install',
            job_type => 'package',
            state    => 'failed',
            exit     => 100,
            changed  => JSON::false()
        },
    );
    $t->post_ok( "/api/v1/task/$multi_task/finish" => \%web01_auth => form =>
          { state => 'failed', exit => 100, step_results => '{' } )
      ->status_is(400);
    $t->post_ok(
        "/api/v1/task/$multi_task/finish" => \%web01_auth => form => {
            state        => 'failed',
            exit         => 100,
            step_results => JSON->new->encode( \@step_results )
        }
    )->status_is(200);
    my $shown_steps =
      run_cmd( $root, 'task.show', { id => $multi_task } )->{row}{step_results};
    is_deeply(
        [ map { $_->{name} . ':' . $_->{state} } @{$shown_steps} ],
        [ 'check:ok', 'install:failed' ],
        'step results kept with the task'
    );
    ok( $shown_steps->[0]{changed}, 'changed kept' );
    is( $shown_steps->[1]{exit}, 100, 'exit kept' );

    # only multi and ensure tasks take them
    my $plain = run_cmd( $root, 'job.create',
        { job_type => 'shell', instance_targets => ['web-01'], job_details => { run => 'true' } } );
    my $plain_task = $plain->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$plain_task/pickup" => \%web01_auth )
      ->status_is(200);
    $t->post_ok(
        "/api/v1/task/$plain_task/finish" => \%web01_auth => form => {
            state        => 'ok',
            exit         => 0,
            step_results => JSON->new->encode( \@step_results )
        }
    )->status_is(400);
    $t->post_ok( "/api/v1/task/$plain_task/finish" => \%web01_auth => form =>
          { state => 'ok', exit => 0 } )->status_is(200);
}

# confirm or roll back, the details and the task result
{
    my %confirm_job = (
        job_type         => 'shell',
        instance_targets => ['web-01'],
        job_details      => {
            run            => 'pfctl -f /etc/pf.conf',
            confirm        => 60,
            confirm_paths  => ['/etc/pf.conf'],
            confirm_notify => { pf => 'reload' }
        }
    );
    ok(
        !eval {
            run_cmd( $root, 'job.create',
                { %confirm_job, run_timeout => 60 } );
            1;
        },
        'confirm must be under the run timeout'
    );
    like( $EVAL_ERROR, qr/"confirm" must be less than the run timeout, 60/,
        'saying so' );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.create',
                {
                    %confirm_job,
                    job_details =>
                      { run => 'true', confirm_paths => ['/etc/pf.conf'] }
                }
            );
            1;
        },
        'confirm_paths needs confirm'
    );
    ok(
        !eval {
            run_cmd(
                $root,
                'job.create',
                {
                    job_type         => 'multi',
                    instance_targets => ['web-01'],
                    job_details      => {
                        steps => [
                            {
                                name     => 'rules',
                                job_type => 'shell',
                                details  => { run => 'true', confirm => 60 }
                            }
                        ]
                    }
                }
            );
            1;
        },
        'not on a step'
    );
    like( $EVAL_ERROR,
        qr/step rules: "confirm" is only valid for the job, not a step/,
        'saying so' );

    my $confirm_created = run_cmd( $root, 'job.create', \%confirm_job );
    is( $confirm_created->{row}{job_details}{confirm}, 60, 'confirm kept' );
    is_deeply( $confirm_created->{row}{job_details}{confirm_notify},
        { pf => 'reload' }, 'confirm_notify kept' );
    my $confirm_payload = JSON->new->decode(
        $jobs->payload(
            $schema->resultset('Job')->find( $confirm_created->{row}{id} )
        )
    );
    is_deeply( $confirm_payload->{job_details}{confirm_paths},
        ['/etc/pf.conf'], 'signing payload covers them' );
    my $confirm_task = $confirm_created->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$confirm_task/pickup" => \%web01_auth )
      ->status_is(200)
      ->json_is( '/job_details/confirm'          => 60 )
      ->json_is( '/job_details/confirm_paths/0'  => '/etc/pf.conf' )
      ->json_is( '/job_details/confirm_notify/pf' => 'reload' );
    $t->post_ok( "/api/v1/task/$confirm_task/finish" => \%web01_auth =>
          form => { state => 'failed', exit => 1, rolled_back => 2 } )
      ->status_is(400)
      ->json_like( '/error' => qr/"rolled_back" must be 0 or 1/ );
    $t->post_ok(
        "/api/v1/task/$confirm_task/finish" => \%web01_auth => form => {
            state           => 'failed',
            exit            => 1,
            rolled_back     => 1,
            rollback_detail => 'could not reach the endpoint within 60s, '
              . ( 'x' x 1200 )
        }
    )->status_is(200);
    my $rolled_row =
      run_cmd( $root, 'task.show', { id => $confirm_task } )->{row};
    is( $rolled_row->{rolled_back}, 1, 'rolled_back stored' );
    is( length( $rolled_row->{rollback_detail} ),
        1000, 'rollback_detail cut to 1000 characters' );
    like(
        $rolled_row->{rollback_detail},
        qr/\Acould not reach the endpoint within 60s/,
        'rollback_detail stored'
    );
    is(
        run_cmd( $root, 'job.show', { id => $confirm_created->{row}{id} } )
          ->{tasks}[0]{rolled_back},
        1,
        'job show has it'
    );
    is(
        run_cmd( $root, 'task.list',
            { job_id => $confirm_created->{row}{id} } )->{rows}[0]
          {rolled_back},
        1,
        'task list has it'
    );

    # a confirmed one, and one with no confirm window
    my $confirmed_created = run_cmd( $root, 'job.create', \%confirm_job );
    my $confirmed_task    = $confirmed_created->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$confirmed_task/pickup" => \%web01_auth )
      ->status_is(200);
    $t->post_ok(
        "/api/v1/task/$confirmed_task/finish" => \%web01_auth => form => {
            state           => 'ok',
            exit            => 0,
            rolled_back     => 0,
            rollback_detail => 'confirmed after 3s'
        }
    )->status_is(200);
    my $confirmed_row =
      run_cmd( $root, 'task.show', { id => $confirmed_task } )->{row};
    is( $confirmed_row->{rolled_back}, 0, 'confirmed is rolled_back 0' );
    is( $confirmed_row->{rollback_detail},
        'confirmed after 3s', 'with its detail' );

    my $no_window = run_cmd( $root, 'job.create',
        { job_type => 'shell', instance_targets => ['web-01'], job_details => { run => 'true' } } );
    my $no_window_task = $no_window->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$no_window_task/pickup" => \%web01_auth )
      ->status_is(200);
    $t->post_ok( "/api/v1/task/$no_window_task/finish" => \%web01_auth =>
          form => { state => 'ok', exit => 0 } )->status_is(200);
    my $no_window_row =
      run_cmd( $root, 'task.show', { id => $no_window_task } )->{row};
    ok( exists( $no_window_row->{rolled_back} ), 'rolled_back is shown' );
    is( $no_window_row->{rolled_back}, undef,
        'and null without a confirm window' );
}

# ensure jobs, handing out each CMDB config the system has
{
    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            packages => { state => { nginx => 'present' } },
            kernel   => { sysctl => { set => { 'vm.swappiness' => 10 } } },
        }
    );
    run_cmd( $root, 'cmdb.sync', {} );
    my $ensure_job = run_cmd(
        $root,
        'job.create',
        {
            job_type         => 'ensure',
            instance_targets => ['web-01'],
            job_details      => { allow_remove => 1 }
        }
    );
    is_deeply(
        $ensure_job->{row}{job_details}{order},
        [qw(repos kernel zfs mounts packages locale users files services logging shares dhcp_server time boot bmc)],
        'order filled in from the config'
    );
    my $ensure_task = $ensure_job->{tasks}[0]{id};
    $t->post_ok( "/api/v1/task/$ensure_task/pickup" => \%web01_auth )
      ->status_is(200)
      ->json_is( '/job_type' => 'ensure' );
    is_deeply(
        [
            sort( keys( %{
                JSON->new->decode(
                    MIME::Base64::decode_base64(
                        $t->tx->res->json->{job_details}{files}{'configs.json'}
                    )
                )
            } ) )
        ],
        [ 'kernel', 'packages' ],
        'only the configs the system has'
    );
    $t->post_ok(
        "/api/v1/task/$ensure_task/finish" => \%web01_auth => form => {
            state        => 'ok',
            exit         => 0,
            step_results => JSON->new->encode(
                [
                    {
                        name     => 'repos',
                        job_type => 'repo_config',
                        state    => 'skipped',
                        why      => 'no repos in the CMDB'
                    }
                ]
            )
        }
    )->status_is(200);

    # how long since it was last ensured, and how far the CMDB covers it
    ok( defined( $schema->resultset('Instance')->find( { name => 'web-01' } )->last_ensure_ok ),
        'an ensure ending ok is recorded' );
    my %listed = map { $_->{full_name} => $_ }
      @{ run_cmd( $root, 'instance.list', { not_ensured => 3600 } )->{rows} };
    ok( !$listed{'www:web:web-01'},  'not listed as not ensured' );
    ok( $listed{'www:web:web-02'},   'one never ensured is' );
    ok( defined( run_cmd( $root, 'instance.show', { name => 'www:web:web-01' } )->{row}{ensured_ago} ),
        'instance.show has ensured_ago' );
    my $coverage = run_cmd( $root, 'cmdb.coverage', { instances => ['web-01'] } );
    is_deeply(
        [ map { [ $_->{full_name}, join( ',', @{ $_->{vars} } ), $_->{coverage} ] } @{ $coverage->{rows} } ],
        [ [ 'www:web:web-01', 'kernel,packages', int( 200 / scalar( @{ $coverage->{of} } ) + 0.5 ) ] ],
        'cmdb.coverage, the vars it has of those set up'
    );
    ok( defined( $coverage->{rows}[0]{ensured_ago} ), 'and when it was ensured' );
    is( $coverage->{coverage}, $coverage->{rows}[0]{coverage}, 'the fleet of one' );

    my $ensure_acl =
      run_cmd( $root, 'acl.create',
        { permission => 'job.create.ensure', nss_users => ['jdoe'] } );
    ok(
        !eval {
            run_cmd(
                $ops,
                'job.create',
                {
                    job_type         => 'ensure',
                    instance_targets => ['web-01'],
                    job_details      => { order => ['packages'] }
                }
            );
            1;
        },
        'ensure needs each type\'s permission'
    );
    like( $EVAL_ERROR, qr/job\.create\.package_config/, 'saying which' );
    run_cmd( $root, 'acl.delete', { id => $ensure_acl->{row}{id} } );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# fstab entries and ZFS datasets, and drift against the mounts and zfs vars
{
    $oslvm_push->(
        fstab => [
            {
                kind         => 'mount',
                mountpoint   => '/srv/nfs',
                device       => 'nas:/srv',
                fstype       => 'nfs',
                options      => 'ro,soft',
                mounted      => JSON::true(),
                mounted_from => 'nas:/srv'
            },
            {
                kind       => 'swap',
                mountpoint => undef,
                device     => '/dev/sda3',
                fstype     => 'swap',
                options    => 'sw',
                mounted    => JSON::true()
            },
        ],
        oslvm_fstab => [
            {
                oslvm      => 'jail/www',
                kind       => 'mount',
                mountpoint => '/srv/data',
                device     => '/data/www',
                fstype     => 'nullfs',
                options    => 'rw',
                mounted    => JSON::false()
            }
        ],
        zfs_datasets => [
            {
                name       => 'zroot/srv',
                type       => 'filesystem',
                mountpoint => '/srv',
                raw        => {
                    properties => { compression => 'zstd', recordsize => '16384' },
                    sources    => { compression => 'local', recordsize => 'local' }
                }
            }
        ],
      )
      ->json_is( '/changes/fstab/added'        => 2 )
      ->json_is( '/changes/oslvm_fstab/added'  => 1 )
      ->json_is( '/changes/zfs_datasets/added' => 1 );
    is_deeply(
        [
            sort map { $_->{key} } @{
                run_cmd( $root, 'inventory.show',
                    { name => 'www:web:web-01', type => 'fstab' } )->{fstab}
            }
        ],
        [ 'fstab|mount|/srv/nfs', 'fstab|swap|/dev/sda3' ],
        'host fstab'
    );

    $dn->config->{cmdb_dir} = $cmdb_dir;
    $write_system->(
        'web-01',
        {
            %web01_vars,
            mounts => {
                mounts => {
                    '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs', options => 'soft,ro' },
                    '/srv/new' => { device => 'nas:/new', fstype => 'nfs' },
                },
                swap  => { '/dev/sda3' => {} },
                jails => {
                    www => { mounts => { '/srv/data' => { device => '/data/www', fstype => 'nullfs' } } }
                },
            },
            zfs => {
                datasets => {
                    'zroot/srv'     => { properties => { compression => 'zstd', recordsize => '16K' } },
                    'zroot/srv/new' => {},
                }
            },
        }
    );
    my $sync = run_cmd( $root, 'cmdb.sync', {} );
    is_deeply( [ @{ $sync->{invalid_mounts} }, @{ $sync->{invalid_zfs} } ], [], 'mounts and zfs vars valid' );
    is_deeply(
        {
            map { $_->{kind} . ' ' . $_->{name} => $_->{status} }
              grep { $_->{kind} =~ /\A(?:mount|swap|zfs)\z/ } @{
                run_cmd( $root, 'cmdb.drift', { instances => ['web-01'] } )
                  ->{rows}
              }
        },
        {
            'mount /srv/nfs'          => 'ok',
            'mount /srv/new'          => 'drift',
            'mount jail/www|/srv/data' => 'drift',
            'swap /dev/sda3'          => 'ok',
            'zfs zroot/srv'           => 'ok',
            'zfs zroot/srv compression' => 'ok',
            'zfs zroot/srv recordsize'  => 'ok',
            'zfs zroot/srv/new'       => 'drift',
        },
        'cmdb.drift mounts, swap, jail mounts, and datasets'
    );

    foreach my $type (qw(mount_config zfs_config)) {
        my $storage_job = run_cmd(
            $root,
            'job.create',
            {
                job_type         => $type,
                instance_targets => ['web-01'],
                job_details      => { allow_remove => 1 }
            }
        );
        my $storage_task = $storage_job->{tasks}[0]{id};
        $t->post_ok( "/api/v1/task/$storage_task/pickup" => \%web01_auth )
          ->status_is(200)
          ->json_is( '/job_type' => $type );
        ok( defined( $t->tx->res->json->{job_details}{files}{'config.json'} ), 'config.json handed out for ' . $type );
        $t->post_ok( "/api/v1/task/$storage_task/finish" => \%web01_auth =>
              form => { state => 'ok', exit => 0 } )->status_is(200);
    }
    ok(
        !eval {
            run_cmd( $ops, 'job.create',
                { job_type => 'zfs_config', instance_targets => ['web-01'] } );
            1;
        },
        'zfs_config needs its permission'
    );
    like( $EVAL_ERROR, qr/job\.create\.zfs_config/, 'saying which' );

    $write_system->( 'web-01', \%web01_vars );
    run_cmd( $root, 'cmdb.sync', {} );
    $dn->config->{cmdb_dir} = '';
}

# how exposed each vulnerability is, and the keys agents trust
{
    my $current = run_cmd( $root, 'inventory.show',
        { name => 'www:web:web-01', type => 'system' } )->{system};
    my %sections = (
        packages => [
            { name => 'openssl', version => '3.0.15', arch => 'amd64' },
            { name => 'libssl3', version => '3.0.15', arch => 'amd64', origin => 'openssl' },
            { name => 'nginx',   version => '1.26.2', arch => 'amd64' },
            { name => 'curl',    version => '8.9.0',  arch => 'amd64' },
            { name => 'zlib1g',  version => '1.3',    arch => 'amd64' },
            { name => 'sudo',    version => '1.9.15', arch => 'amd64' },
        ],
        vulnerabilities => [
            { package => 'openssl', vuln_id => 'CVE-2099-0001', severity => 'high',   fixed_version => '3.0.16' },
            { package => 'curl',    vuln_id => 'CVE-2099-0002', severity => 'medium', fixed_version => '8.9.1' },
            { package => 'zlib1g',  vuln_id => 'CVE-2099-0003', severity => 'low',    fixed_version => '1.3.1' },
            { package => 'sudo',    vuln_id => 'CVE-2099-0004', severity => 'high',   fixed_version => '1.9.16' },
            {
                package  => 'lodash',
                vuln_id  => 'CVE-2099-0005',
                severity => 'high',
                target   => '/srv/app/package-lock.json'
            },
        ],
        listening => [
            {
                protocol => 'tcp',
                address  => '0.0.0.0',
                port     => 443,
                commands => 'nginx',
                users    => 'www-data',
                packages => 'libc6,libssl3,nginx'
            },
            {
                protocol => 'tcp',
                address  => '127.0.0.1',
                port     => 8080,
                commands => 'app',
                packages => 'curl,libc6'
            },
        ],
        running_packages => [
            { package => 'nginx',  commands => 'nginx', services => 'nginx.service' },
            { package => 'zlib1g', commands => 'cron',  services => 'cron.service' },
        ],
        trust_keys => [
            {
                fingerprint => 'SHA256:exposuretestcurrent',
                algorithm   => 'ssh-ed25519',
                principals  => 'jdoe',
                source      => 'allowed_signers',
                active      => JSON::true(),
            },
            {
                fingerprint => 'SHA256:exposuretestremoved',
                algorithm   => 'ssh-ed25519',
                principals  => 'asmith',
                source      => 'keyring',
                active      => JSON::true(),
            },
            {
                fingerprint => 'SHA256:exposuretestunknown',
                algorithm   => 'ssh-ed25519',
                principals  => 'Ops',
                source      => 'allowed_signers',
                active      => JSON::true(),
            },
            {
                fingerprint  => 'SHA256:exposuretestexpired',
                algorithm    => 'ssh-ed25519',
                principals   => 'jdoe',
                source       => 'allowed_signers',
                valid_before => '20200101Z',
                active       => JSON::true(),
            },
        ],
        agent_settings => [
            {
                signing_enforced    => JSON::true(),
                required_signatures => 2,
                unsigned_job_types  => 'inventory,sneck_fetch',
                keyring_job_id      => 1,
                file_paths          => ['/etc/motd'],
                inventory           => { skip => ['bmc'] },
            }
        ],
    );
    $t->post_ok(
        '/api/v1/inventory' => \%web01_auth => json => {
            format_version => 1,
            system         => $current,
            skipped        => [@hardware],
            %sections,
        }
    )->status_is(200)
      ->json_is( '/changes/running_packages/added' => 2 )
      ->json_is( '/changes/trust_keys/added'       => 4 );
    my $show = sub {
        my ($type) = @_;
        return run_cmd( $root, 'inventory.show',
            { name => 'www:web:web-01', type => $type } )->{$type};
    };
    is_deeply(
        { map { $_->{port} => $_->{packages} } @{ $show->('listening') } },
        { 443 => 'libc6,libssl3,nginx', 8080 => 'curl,libc6' },
        'listening packages stored'
    );
    is( scalar( grep { ( $_->{principals} // '' ) eq 'Ops' } @{ $show->('trust_keys') } ),
        1, 'principals keep their case' );
    is_deeply( $show->('agent_settings')->[0]{file_paths}, ['/etc/motd'], 'agent settings stored' );
    my $found = run_cmd( $root, 'inventory.find', { value => 'SHA256:exposuretestunknown' } );
    is_deeply( [ map { @{ $_->{matched} } } @{ $found->{rows} } ], ['fingerprint'], 'find a trusted key' );

    # exposure
    my $listed = run_cmd( $root, 'vuln.list', { instances => ['web-01'] } )->{rows};
    is_deeply(
        { map { $_->{vuln_id} => [ $_->{exposure}, $_->{exposed_on} ] } @{$listed} },
        {
            'CVE-2099-0001' => [ 'listening', 'tcp/443 nginx' ],
            'CVE-2099-0002' => [ 'local',     'tcp/8080 app' ],
            'CVE-2099-0003' => [ 'running',   undef ],
            'CVE-2099-0004' => [ 'installed', undef ],
            'CVE-2099-0005' => [ undef,       undef ],
        },
        'exposure, openssl via libssl3 built from it, a language package not known'
    );
    is_deeply(
        [ map { $_->{exposure} // 'unknown' } @{$listed} ],
        [qw(listening local running installed unknown)],
        'the most exposed first'
    );
    is_deeply(
        [
            sort map { $_->{vuln_id} } @{
                run_cmd( $root, 'vuln.list', { instances => ['web-01'], exposure => [ 'local', 'running' ] } )
                  ->{rows}
            }
        ],
        [ 'CVE-2099-0002', 'CVE-2099-0003' ],
        'vuln.list by exposure'
    );
    is(
        scalar(
            @{ run_cmd( $root, 'vuln.list', { instances => ['web-01'], exposure => ['unknown'] } )->{rows} }
        ),
        1,
        'unknown matches those not known'
    );
    ok( !eval { run_cmd( $root, 'vuln.list', { exposure => ['nope'] } ); 1 }, 'bad exposure refused' );
    like( $EVAL_ERROR, qr/unknown exposure "nope"/, 'saying so' );
    my ($summary_row) = grep { $_->{vuln_id} eq 'CVE-2099-0001' }
      @{ run_cmd( $root, 'vuln.summary', { instances => ['web-01'] } )->{rows} };
    is( $summary_row->{exposed}, 1, 'vuln.summary exposed' );
    my $fix = run_cmd( $root, 'vuln.fix', { instances => ['web-01'], dry_run => 1 } );
    is_deeply( $fix->{exposure}, { 'www:web:web-01' => 'listening' }, 'vuln.fix the most exposed per instance' );
    ok( !exists( $fix->{values}{priority_ids} ), 'priority_ids not shown' );

    # those given first fill the first stages
    my @ids = sort { $a <=> $b } map { $_->id } $schema->resultset('Instance')->search( {}, { rows => 3 } )->all;
    my $plan = $daemon->{jobs}->plan(
        job_type     => 'shell',
        job_details  => { run => 'uptime' },
        instance_ids => \@ids,
        priority_ids => [ $ids[-1] ],
        batch        => 1,
    );
    is( $plan->{stages}[0][0]{id}, $ids[-1], 'priority_ids go first' );

    # trust
    my $user_keys = $schema->resultset('UserKey');
    foreach my $pair ( [ 'jdoe', 'current' ], [ 'asmith', 'removed' ] ) {
        $user_keys->create(
            {
                user_name   => $pair->[0],
                public_key  => 'ssh-ed25519 AAAAexposuretest' . $pair->[1],
                fingerprint => 'SHA256:exposuretest' . $pair->[1],
                key_type    => 'ED25519',
                bits        => 256,
            }
        );
    }
    $user_keys->search( { fingerprint => 'SHA256:exposuretestremoved' } )->delete;
    my $trust = sub {
        my (%args) = @_;
        return run_cmd( $root, 'trust.list', { instances => ['web-01'], %args } )->{rows};
    };
    is_deeply(
        { map { $_->{fingerprint} => [ $_->{status}, $_->{user} ] } @{ $trust->() } },
        {
            'SHA256:exposuretestcurrent' => [ 'current', 'jdoe' ],
            'SHA256:exposuretestremoved' => [ 'removed', 'asmith' ],
            'SHA256:exposuretestunknown' => [ 'unknown', undef ],
            'SHA256:exposuretestexpired' => [ 'expired', undef ],
        },
        'trust.list, a removed key still trusted'
    );
    is_deeply( [ map { $_->{fingerprint} } @{ $trust->( statuses => ['removed'] ) } ],
        ['SHA256:exposuretestremoved'], 'by status' );
    is_deeply( [ map { $_->{fingerprint} } @{ $trust->( keys => ['asmith'] ) } ],
        ['SHA256:exposuretestremoved'], 'by the user it was of' );
    is( scalar( @{ $trust->( sources => ['keyring'] ) } ), 1, 'by source' );
    ok( !eval { $trust->( statuses => ['nope'] ); 1 }, 'bad status refused' );
    my $trust_summary = run_cmd( $root, 'trust.summary', { instances => ['web-01'] } );
    is( $trust_summary->{rows}[0]{status}, 'removed', 'trust.summary, removed keys first' );
    is_deeply(
        [ @{ $trust_summary->{rows}[0] }{qw(instances keyring allowed_signers)} ],
        [ 1, 1, 0 ],
        'counted by source'
    );
    ok( !grep( { $_ eq 'www:web:web-01' } @{ $trust_summary->{not_enforced} } ), 'it enforces signing' );
    if ( defined( $trust_summary->{newest_keyring} ) && $trust_summary->{newest_keyring} > 1 ) {
        is_deeply( [ map { $_->{full_name} } @{ $trust_summary->{keyring_behind} } ],
            ['www:web:web-01'], 'its keyring is behind' );
    }
    $user_keys->search( { fingerprint => 'SHA256:exposuretestcurrent' } )->delete;
}

# evidence documents, their hashes, copies, and signatures
{
    my $created =
      run_cmd( $root, 'evidence.create', { instances => ['web-01'] } );
    is( scalar( @{ $created->{documents} } ),
        1, 'evidence.create, one document' );
    my $document = $created->{documents}[0];
    my $bytes    = MIME::Base64::decode_base64( $document->{content} );
    is(
        $document->{sha256},
        Digest::SHA::sha256_hex($bytes),
        'its hash is of its bytes'
    );
    is(
        $document->{file_name},
        'evidence-' . $document->{id} . '.json',
        'named by its ID'
    );
    is_deeply( $document->{instances}, ['www:web:web-01'], 'its instances' );
    my ($audited) = grep { $_->{event} eq 'evidence.create' }
      map { JSON::decode_json($_) } @daemon_audit;
    is_deeply(
        $audited->{evidence},
        [
            {
                id     => $document->{id},
                sha256 => $document->{sha256},
                label  => undef
            }
        ],
        'the hash is in the audit log'
    );
    my $decoded = JSON::decode_json($bytes);
    is_deeply(
        $decoded->{sections},
        [@Monitoring::Sneck::DangerNoodle::Evidence::SECTIONS],
        'every section by default'
    );
    is( $decoded->{created_by}, 'nss:root', 'who made it' );
    is_deeply(
        $decoded->{filter},
        { instances => ['web-01'] },
        'the filter, empty lists left out'
    );
    my $instance = $decoded->{instances}[0];
    is( $instance->{full_name}, 'www:web:web-01', 'the instance' );
    ok( defined( $instance->{inventory}{packages}[0] ), 'its inventory' );
    ok( !exists( $instance->{inventory}{packages}[0]{instance_id} ),
        'without database columns' );
    my ($vuln) =
      grep { $_->{vuln_id} eq 'CVE-2099-0001' } @{ $instance->{vulns} };
    is( $vuln->{exposure}, 'listening', 'its vulns, with exposure' );
    is( scalar( @{ $instance->{trust}{keys} } ),
        4, 'the keys its agent trusts' );
    ok( ref( $instance->{jobs} ) eq 'ARRAY', 'its jobs' );
    ok( !grep( { exists( $_->{job_details} ) } @{ $instance->{jobs} } ),
        'without job details' );
    ok( defined( $decoded->{since} ), 'the period' );

    foreach my $pair (
        [ 'markdown', qr/\A# Evidence \d+\n/,   'md' ],
        [ 'text',     qr/\AEvidence \d+\n=+\n/, 'txt' ]
      )
    {
        my ( $format, $start, $extension ) = @{$pair};
        my $made = run_cmd(
            $root,
            'evidence.create',
            {
                instances => ['web-01'],
                format    => $format,
                sections  => [ 'instance', 'vulns' ]
            }
        )->{documents}[0];
        my $made_bytes = MIME::Base64::decode_base64( $made->{content} );
        like( $made_bytes, $start,            $format . ' format' );
        like( $made_bytes, qr/CVE-2099-0001/, $format . ' has the vulns' );
        unlike( $made_bytes, qr/Inventory/,
            $format . ' only the sections asked for' );
        is(
            $made->{sha256},
            Digest::SHA::sha256_hex($made_bytes),
            $format . ' hash is of those bytes'
        );
        like( $made->{file_name}, qr/\.\Q$extension\E\z/,
            $format . ' file name' );
    }

    my $split = run_cmd( $root, 'evidence.create',
        { split => 'group', sections => ['instance'] } );
    is_deeply(
        [ sort map { $_->{label} } @{ $split->{documents} } ],
        [
            sort( keys(
                    %{
                        {
                            map { $_->{group} => 1 }
                              values( %{ $daemon->_instance_targets } )
                        }
                    }
            ) )
        ],
        'split by group'
    );

    foreach my $bad (
        [ { format    => 'pdf' },            qr/unknown format/ ],
        [ { sections  => ['nope'] },         qr/unknown section/ ],
        [ { split     => 'slug' },           qr/split/ ],
        [ { instances => ['nothing-here'] }, qr/no instances match/ ]
      )
    {
        ok( !eval { run_cmd( $root, 'evidence.create', $bad->[0] ); 1 },
            'refused' );
        like( $EVAL_ERROR, $bad->[1], 'saying why' );
    }

    my $listed = run_cmd( $root, 'evidence.list', {} )->{rows};
    ok( grep( { $_->{id} == $document->{id} } @{$listed} ), 'evidence.list' );
    my $shown =
      run_cmd( $root, 'evidence.show', { id => $document->{id} } )->{row};
    is( $shown->{sha256}, $document->{sha256}, 'evidence.show' );
    my $got = run_cmd( $root, 'evidence.get', { id => $document->{id} } );
    is( MIME::Base64::decode_base64( $got->{content} ),
        $bytes, 'evidence.get gives the copy kept' );
    my $verified =
      run_cmd( $root, 'evidence.verify', { sha256 => $document->{sha256} } );
    is_deeply(
        [ map { $_->{id} } @{ $verified->{matches} } ],
        [ $document->{id} ],
        'evidence.verify by hash'
    );
    is(
        scalar(
            @{
                run_cmd( $root, 'evidence.verify', { sha256 => '0' x 64 } )
                  ->{matches}
            }
        ),
        0,
        'a hash it never made'
    );

  SKIP: {
        skip( 'ssh-keygen not found', 9 )
          if !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' );
        my $key_path = $dir . '/evidence_key';
        system(
            'ssh-keygen', '-q', '-t',       'ed25519', '-N',
            '',           '-C', 'evidence', '-f',      $key_path
          ) == 0
          or die('ssh-keygen failed');
        my $signature = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::EVIDENCE_NAMESPACE )
          ->sign_string( $bytes, $key_path );
        my $job_signature =
          Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE )
          ->sign_string( $bytes, $key_path );
        ok(
            !eval {
                run_cmd( $root, 'evidence.sign',
                    { id => $document->{id}, signature => $job_signature } );
                1;
            },
            'a job signature is no evidence signature'
        );
        my $signed = run_cmd( $root, 'evidence.sign',
            { id => $document->{id}, signature => $signature } );
        is( $signed->{row}{signatures}, 1, 'evidence.sign' );
        is( $signed->{row}{signing}[0]{key_status},
            'unknown', 'a key the key table lacks' );
        ok(
            !eval {
                run_cmd( $root, 'evidence.sign',
                    { id => $document->{id}, signature => $signature } );
                1;
            },
            'the same key twice refused'
        );
        my $other_signature =
          Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::EVIDENCE_NAMESPACE )
          ->sign_string( $bytes . "\n", $key_path );
        ok(
            !eval {
                run_cmd( $root, 'evidence.sign',
                    { id => $document->{id}, signature => $other_signature } );
                1;
            },
            'a signature over other bytes refused'
        );
        my $checked = run_cmd(
            $root,
            'evidence.verify',
            {
                sha256     => $document->{sha256},
                signatures => [ $signature, $other_signature ]
            }
        )->{signatures};
        is( $checked->[0]{valid}, 1, 'evidence.verify, a good signature' );
        like( $checked->[0]{fingerprint}, qr/\ASHA256:/, 'and its key' );
        is( $checked->[1]{valid}, 0, 'a bad one' );
        is(
            scalar(
                @{
                    run_cmd( $root, 'evidence.get', { id => $document->{id} } )
                      ->{signatures}
                }
            ),
            1,
            'evidence.get gives the signatures'
        );
    }

    # one permission, granting what is in the document
    ok(
        !eval {
            run_cmd( $ops, 'evidence.create', { instances => ['web-01'] } );
            1;
        },
        'evidence denied by default'
    );
    my $acl_row = run_cmd(
        $root,
        'acl.create',
        {
            permission => 'evidence',
            nss_groups => ['ops'],
            instances  => ['web-01']
        }
    )->{row};
    my $ops_made = run_cmd( $ops, 'evidence.create',
        { sections => [ 'inventory', 'compliance' ] } )->{documents}[0];
    is_deeply( $ops_made->{instances},
        ['www:web:web-01'], 'only the instances it covers' );
    ok(
        defined(
            JSON::decode_json(
                MIME::Base64::decode_base64( $ops_made->{content} )
            )->{instances}[0]{inventory}{packages}[0]
        ),
        'the inventory, as evidence'
    );
    ok(
        !eval {
            run_cmd( $ops, 'inventory.show',
                { name => 'www:web:web-01', type => 'packages' } );
            1;
        },
        'while inventory.show is refused'
    );
    my $everything =
      run_cmd( $root, 'evidence.create', { sections => ['instance'] } )
      ->{documents}[0];
    my @ops_listed =
      map { $_->{id} } @{ run_cmd( $ops, 'evidence.list', {} )->{rows} };
    ok( grep( { $_ == $ops_made->{id} } @ops_listed ), 'its own listed' );
    ok(
        !grep( { $_ == $everything->{id} } @ops_listed ),
        'not one of instances it does not cover'
    );
    ok(
        !eval {
            run_cmd( $ops, 'evidence.get', { id => $everything->{id} } );
            1;
        },
        'nor can it get it'
    );
    like( $EVAL_ERROR, qr/permission denied: evidence/, 'saying so' );
    run_cmd( $root, 'acl.delete', { id => $acl_row->{id} } );
}

# deleting the instance removes its inventory
run_cmd( $root, 'instance.delete', { name => 'www:web:web-01' } );
is( $schema->resultset('InvAreaUsbDevices')->count,
    0, 'inventory removed with instance' );
is(
    $schema->resultset('ComplianceResult')
      ->search( { instance_id => $web01->id } )
      ->count,
    0,
    'compliance removed with instance'
);

# Closes every database handle while the server is still up, then stops
# it. Otherwise global destruction may stop it first, and cached
# statements then fail to deallocate, printing "(in cleanup)" errors.
DBI->visit_handles(
    sub {
        my ( $handle, $info ) = @_;
        if ( $handle->{Type} eq 'db' ) {
            %{ $handle->{CachedKids} // {} } = ();
            $handle->disconnect;
        }
        return 1;
    }
);
undef $test_pg;

done_testing;
