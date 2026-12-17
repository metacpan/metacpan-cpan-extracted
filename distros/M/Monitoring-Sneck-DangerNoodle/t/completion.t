#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use Monitoring::Sneck::DangerNoodle::App;

my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($completion) = $app->prepare_command('completion');
isa_ok( $completion,
    'Monitoring::Sneck::DangerNoodle::App::Command::completion' );

# option_actions may only name options and actions the command has
foreach my $plugin ( sort $app->command_plugins ) {
    next if !$plugin->can('option_actions');
    my %options = map { $_->{names}[0] => 1 }
      map { $completion->parse_opt_spec($_) } $plugin->opt_spec($app);
    my $actions = $plugin->actions;
    foreach my $option ( sort keys( %{ $plugin->option_actions } ) ) {
        ok( $options{$option},
            $plugin . ' option_actions option ' . $option . ' exists' );
        foreach my $action ( @{ $plugin->option_actions->{$option} } ) {
            ok( $actions->{$action},
                    $plugin
                  . ' option_actions '
                  . $option
                  . ' action '
                  . $action
                  . ' exists' );
        }
    }
} ## end foreach my $plugin ( sort $app->command_plugins)

# option_names and arg_names may only use known kinds, and arg_names only
# actions the command has
my %known_kinds =
  ( %{ $completion->name_sources }, map { $_ => 1 } $completion->shell_kinds );
my $kind_known =
  sub { my ($kind) = @_; return $known_kinds{ $kind =~ s/\Apair-//r } };
foreach my $plugin ( sort $app->command_plugins ) {
    next if !$plugin->can('arg_names');
    foreach my $kind ( values( %{ $plugin->option_names } ) ) {
        ok( $kind_known->($kind),
            $plugin . ' option_names kind ' . $kind . ' known' );
    }
    foreach my $action ( sort keys( %{ $plugin->arg_names } ) ) {
        ok( $plugin->actions->{$action},
            $plugin . ' arg_names action ' . $action . ' exists' );
        my $kinds = $plugin->arg_names->{$action};
        my @kinds = ($kinds);
        if ( ref($kinds) ) {
            @kinds = @{$kinds};
        }
        foreach my $kind ( grep { defined($_) } @kinds ) {
            ok( $kind_known->($kind),
                    $plugin
                  . ' arg_names '
                  . $action
                  . ' kind '
                  . $kind
                  . ' known' );
        }
    }
} ## end foreach my $plugin ( sort $app->command_plugins)

# option_values may only name options taking a value, each with values
foreach my $plugin ( sort $app->command_plugins ) {
    next if !$plugin->can('option_values');
    my %valued = map { $_->{names}[0] => 1 }
      grep { defined( $_->{value} ) }
      map { $completion->parse_opt_spec($_) } $plugin->opt_spec($app);
    my $values = eval { $plugin->option_values };
  SKIP: {
        skip(
            $plugin
              . ' option_values failed to load: '
              . ( split( /\n/, $EVAL_ERROR ) )[0],
            1
        ) if !defined($values);
        foreach my $option ( sort keys( %{$values} ) ) {
            ok(
                $valued{$option}
                  && ref( $values->{$option} ) eq 'ARRAY'
                  && @{ $values->{$option} },
                $plugin
                  . ' option_values '
                  . $option
                  . ' takes a value and has values'
            );
        }
    }
} ## end foreach my $plugin ( sort $app->command_plugins)

# hardcoded values must match where they come from
my %job_values =
  %{ Monitoring::Sneck::DangerNoodle::App::Command::job->option_values };
open(
    my $migrations,
    '<',
    $INC{'Monitoring/Sneck/DangerNoodle/Migrations.pm'}
      // 'lib/Monitoring/Sneck/DangerNoodle/Migrations.pm'
) or die $OS_ERROR;
my ($job_states) = do { local $INPUT_RECORD_SEPARATOR; <$migrations> }
  =~ /CREATE TYPE job_state AS ENUM \(([^)]*)\)/;
close($migrations);
is_deeply(
    [ sort @{ $job_values{state} } ],
    [ sort( $job_states =~ /'(\w+)'/g ) ],
    'job --state values match job_state'
);
SKIP: {
    skip( 'Monitoring::Sneck::DangerNoodle::Daemon failed to load', 3 )
      if !eval { require Monitoring::Sneck::DangerNoodle::Daemon; 1 };
    no warnings 'once';
    is_deeply(
        Monitoring::Sneck::DangerNoodle::App::Command::vuln->option_values
          ->{severity},
        \@Monitoring::Sneck::DangerNoodle::Daemon::SEVERITIES,
        'vuln --severity values match @SEVERITIES'
    );
    is_deeply(
        Monitoring::Sneck::DangerNoodle::App::Command::vuln->option_values
          ->{exposure},
        \@Monitoring::Sneck::DangerNoodle::Daemon::EXPOSURES,
        'vuln --exposure values match @EXPOSURES'
    );
    is_deeply(
        Monitoring::Sneck::DangerNoodle::App::Command::trust->option_values
          ->{status},
        \@Monitoring::Sneck::DangerNoodle::Daemon::TRUST_STATUSES,
        'trust --status values match @TRUST_STATUSES'
    );
} ## end SKIP:

{
    require Monitoring::Sneck::DangerNoodle::Evidence;
    no warnings 'once';
    my $evidence_values =
      Monitoring::Sneck::DangerNoodle::App::Command::evidence->option_values;
    is_deeply(
        $evidence_values->{section},
        \@Monitoring::Sneck::DangerNoodle::Evidence::SECTIONS,
        'evidence --section values match @SECTIONS'
    );
    is_deeply(
        $evidence_values->{format},
        \@Monitoring::Sneck::DangerNoodle::Evidence::FORMATS,
        'evidence --format values match @FORMATS'
    );
}

{
    no warnings 'redefine';
    my @called;
    local *Monitoring::Sneck::DangerNoodle::App::Command::completion::call =
      sub {
        push( @called, $_[1] );
        return {
            rows => [
                { full_name => 'b:x:2' },
                { full_name => 'a:x:1' },
                { full_name => 'a:x:1' },
                {}
            ]
        };
      };
    my $printed = '';
    open( my $out, '>', \$printed ) or die $OS_ERROR;
    my $stdout = select($out);
    $completion->action_names( {}, 'full-name' );
    $completion->action_names( {}, 'bogus' );
    select($stdout);
    close($out);
    is( $printed, "a:x:1\nb:x:2\n", 'names sorted and unique' );
    is_deeply( \@called, ['instance.list'],
        'names calls the list command, not for unknown kinds' );

    local *Monitoring::Sneck::DangerNoodle::App::Command::completion::call =
      sub { die "denied\n" };
    $printed = '';
    open( $out, '>', \$printed ) or die $OS_ERROR;
    $stdout = select($out);
    $completion->action_names( {}, 'slug' );
    select($stdout);
    close($out);
    is( $printed, '', 'names prints nothing on error' );

    my %replies = (
        'slug.list'  => { rows => [ { name => 'www' }, { name => 'mail' } ] },
        'group.list' => { rows => [ { name => 'web' } ] },
        'job.list'   => {
            rows => [
                { id => 2, state => 'done', job_type => 'shell', name => '' },
                { id => 1 }
            ]
        },
        'acl.list' => {
            rows => [
                {
                    id         => 3,
                    permission => 'job.list',
                    nss_users  => [ 'ops', 'dev' ]
                }
            ]
        },
        'waiver.list' => {
            rows => [
                { id => 4, description => "two\nlines", until => '2027-01-01' }
            ]
        },
    );
    $replies{'task.list'} = {
        rows => [
            { id => 21, job_id => 2, state => 'pending' },
            {
                id        => 20,
                job_id    => 2,
                full_name => 'www:web:host1',
                state     => 'done'
            },
            { id => 11, job_id => 1, state => 'pending' },
            {
                id        => 10,
                job_id    => 1,
                full_name => 'www:web:host1',
                state     => 'done'
            },
        ]
    };
    local *Monitoring::Sneck::DangerNoodle::App::Command::completion::call =
      sub { return $replies{ $_[1] } };

    foreach my $test (
        [ 'slug-group', "mail:web:\nwww:web:\n" ],
        [
            'task',
"10\tjob 1, www:web:host1, done\n11\tjob 1, pending\n20\tjob 2, www:web:host1, done\n21\tjob 2, pending\n"
        ],
        [ 'job',    "1\n2\tdone, shell\n" ],
        [ 'acl',    "3\tjob.list, ops dev\n" ],
        [ 'waiver', "4\ttwo lines, 2027-01-01\n" ],
      )
    {
        $printed = '';
        open( $out, '>', \$printed ) or die $OS_ERROR;
        $stdout = select($out);
        $completion->action_names( {}, $test->[0] );
        select($stdout);
        close($out);
        is( $printed, $test->[1], 'names ' . $test->[0] );
    } ## end foreach my $test ( [ 'slug-group', "mail:web:\nwww:web:\n"...])
}

# inventory and job types, the CLI's own plus those only the daemon knows
{
    no warnings qw(redefine once);
    my $names_of = sub {
        my ($kind) = @_;
        my $printed = '';
        open( my $out, '>', \$printed ) or die $OS_ERROR;
        my $stdout = select($out);
        $completion->action_names( {}, $kind );
        select($stdout);
        close($out);
        return { map { $_ => 1 } split( /\n/, $printed ) };
    };

    local *Monitoring::Sneck::DangerNoodle::App::Command::completion::call =
      sub {
        return {
            sections       => [ 'poudriere_jails', 'Bad Name', undef ],
            unit_job_types => ['poudriere_config'],
        } if $_[1] eq 'inventory.names';
        die "unexpected call\n";
      };
    my $inventory_types = $names_of->('inventory-type');
    ok( $inventory_types->{usb_devices} && $inventory_types->{poudriere_jails},
        'inventory types, with sections from the daemon' );
    ok( !$inventory_types->{'Bad Name'}, 'bad names from the daemon dropped' );
    my $job_types = $names_of->('job-type');
    ok( $job_types->{shell} && $job_types->{poudriere_config},
        'job types, with unit job types from the daemon' );

    local *Monitoring::Sneck::DangerNoodle::App::Command::completion::call =
      sub { die "no daemon\n" };
    $inventory_types = $names_of->('inventory-type');
    ok( $inventory_types->{usb_devices} && !$inventory_types->{poudriere_jails},
        'inventory types without the daemon' );
    ok( $names_of->('job-type')->{shell}, 'job types without the daemon' );

    local $Monitoring::Sneck::DangerNoodle::App::Command::completion::NAMES_TIMEOUT
      = 1;
    local *Monitoring::Sneck::DangerNoodle::App::Command::completion::call =
      sub { sleep(5); return { sections => ['poudriere_jails'] } };
    $inventory_types = $names_of->('inventory-type');
    ok( $inventory_types->{usb_devices} && !$inventory_types->{poudriere_jails},
        'inventory types when the daemon times out' );
}

is_deeply(
    [ $completion->parse_opt_spec( [ 'slug|s=s@', 'slug patterns' ] ) ],
    [
        {
            names       => [ 'slug', 's' ],
            value       => 'required',
            repeat      => 1,
            negate      => 0,
            description => 'slug patterns'
        }
    ],
    'parse_opt_spec repeatable'
);
is_deeply(
    [
        $completion->option_flags(
            $completion->parse_opt_spec( [ 'stream!', 'stream it' ] )
        )
    ],
    [ '--stream', '--no-stream' ],
    'option_flags negatable'
);
is( $completion->parse_opt_spec( [ 'allow-default-cmdb:s', 'x' ] )->{value},
    'optional', 'parse_opt_spec optional value' );
is_deeply( [ $completion->parse_opt_spec( [] ) ], [], 'parse_opt_spec spacer' );

my $data   = $completion->completion_data;
my ($job)  = grep { $_->{name} eq 'job' } @{ $data->{commands} };
my %list   = map  { $_->{names}[0] => 1 } @{ $job->{action_options}{list} };
my %output = map  { $_->{names}[0] => 1 } @{ $job->{action_options}{output} };
ok( $list{state}    && !$list{follow},  'job list options' );
ok( $output{follow} && !$output{state}, 'job output options' );
my ($whoami) = grep { $_->{name} eq 'whoami' } @{ $data->{commands} };
is_deeply( $whoami->{actions}, [], 'whoami takes no actions' );
my ($slug_option) = grep { $_->{names}[0] eq 'slug' } @{ $job->{options} };
is( $slug_option->{kind}, 'slug', 'job --slug completes slugs' );
my ($instance) = grep { $_->{name} eq 'instance' } @{ $data->{commands} };
is_deeply( $instance->{arg_kinds}{show},
    ['full-name'], 'instance show completes full names' );
is_deeply(
    $instance->{arg_kinds}{move},
    [ 'full-name', 'slug-group' ],
    'instance move completes both args'
);
is_deeply( $job->{arg_kinds}{rerun}, ['job'], 'job rerun completes job IDs' );
is_deeply( $job->{arg_kinds}{output},
    ['task'], 'job output completes task IDs' );
is_deeply( $job->{arg_kinds}{'task-show'},
    ['task'], 'job task-show completes task IDs' );
my ($task_command) = grep { $_->{name} eq 'task' } @{ $data->{commands} };
my %type_kinds;
foreach my $command ( @{ $data->{commands} } ) {
    my ($type_option) =
      grep { $_->{names}[0] eq 'type' } @{ $command->{options} };
    next if !defined($type_option);
    $type_kinds{ $command->{name} } = $type_option->{kind} // '';
}
is_deeply(
    \%type_kinds,
    {
        job       => 'job-type',
        cron      => 'job-type',
        template  => 'job-type',
        task      => 'job-type',
        inventory => 'inventory-type',
        evidence  => 'inventory-type',
    },
    '--type completes job or inventory types'
);
is_deeply( $task_command->{arg_kinds}{output},
    ['task'], 'task output completes task IDs' );
my %task_list =
  map { $_->{names}[0] => 1 } @{ $task_command->{action_options}{list} };
ok( $task_list{state} && $task_list{slug} && !$task_list{follow},
    'task list options' );

my $bash = $completion->bash_script;
my $zsh  = $completion->zsh_script;
like( $bash, qr/^complete -F _dangernoodle dangernoodle$/m, 'bash script' );
like(
    $bash,
    qr/^\t\t'job list'\) echo '[^']*--state= /m,
    'bash job list has --state'
);
like( $zsh, qr/\A#compdef dangernoodle\n/, 'zsh script' );
like(
    $bash,
    qr/^\t\t'job --slug'\|'job -s'\) echo slug ;;$/m,
    'bash job --slug kind'
);
like(
    $zsh,
    qr/'\*--slug=\[slug patterns\]:slug:_dangernoodle_names slug'/,
    'zsh job --slug kind'
);
like(
    $bash,
    qr/^\t\t'job --which'\) echo 'stdout stderr combined' ;;$/m,
    'bash job --which values'
);
like(
    $zsh,
    qr/^\t\t\('job which'\) values=\( 'stdout' 'stderr' 'combined' \) ;;$/m,
    'zsh job --which values'
);
like(
    $zsh,
    qr/'\(--which\)--which=\[[^]]*\]:which:_dangernoodle_values job which'/,
    'zsh job --which spec'
);

my $dir = tempdir( CLEANUP => 1 );
foreach my $shell ( [ 'bash', $bash ], [ 'zsh', $zsh ] ) {
    my ( $name, $script ) = @{$shell};
  SKIP: {
        skip( $name . ' not found', 1 )
          if !grep { -x $_ . '/' . $name } split( /:/, $ENV{PATH} // '' );
        open( my $fh, '>', $dir . '/' . $name ) or die $OS_ERROR;
        print $fh $script;
        close($fh);
        is( system( $name, '-n', $dir . '/' . $name ), 0, $name . ' -n' );
    }
} ## end foreach my $shell ( [ 'bash', $bash ], [ 'zsh',...])

done_testing;
