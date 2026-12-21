#!/usr/bin/env perl
use v5.36;
use lib 'lib';
use Test2::V0;
use File::Temp qw(tempdir);
use File::Spec;
use JSON::PP qw(decode_json);

use Concierge::Desk::Setup;
use Concierge;
use Concierge::Desk::UnavailableComponent;

# ==============================================================================
# Fake components satisfying the duck-typed Concierge::Desk::Component
# contract, used to exercise the generic components-loading mechanism in
# isolation, without depending on any real installed component.
# ==============================================================================

package Fake::Good::Component {
    sub new ($class, $payload = undef) {
        return bless { payload => $payload }, $class;
    }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', greeting => 'hello', dir => $config->{dir} };
    }
    sub greet ($self) {
        return { success => 1, message => $self->{payload}{greeting} };
    }
}

package Fake::BuildFails::Component {
    # setup() always fails -- build_desk() must fail the whole build.
    sub new ($class, $payload = undef) { return bless {}, $class; }
    sub setup ($self, $config) {
        return { success => 0, message => "fake setup deliberately fails for '$config->{name}'" };
    }
}

package Fake::RuntimeFails::Component {
    # setup() succeeds at build time; new() dies at open_desk() runtime
    # (i.e. when called with a defined payload -- the bare build-time
    # new() call must still succeed for setup() to run at all).
    sub new ($class, $payload = undef) {
        die "Fake::RuntimeFails::Component deliberately dies in new()\n" if defined $payload;
        return bless {}, $class;
    }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir} };
    }
}

package Fake::RetrySucceeds::Component {
    # new() dies on every attempt up through $fail_until, then succeeds --
    # exercises open_desk()'s open-time retry_attempts/retry_delay.
    our $new_calls  = 0;
    our $fail_until = 0;
    sub new ($class, $payload = undef) {
        $new_calls++;
        die "Fake::RetrySucceeds::Component deliberately dies on attempt $new_calls\n"
            if defined $payload && $new_calls <= $fail_until;
        return bless { payload => $payload }, $class;
    }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir} };
    }
    sub greet ($self) {
        return { success => 1, message => 'hello from RetrySucceeds' };
    }
}

package Fake::AlwaysFails::Component {
    # new() always dies when given a payload -- used to confirm
    # retry_attempts is honored exactly (no more, no fewer) before
    # falling back to UnavailableComponent.
    our $new_calls = 0;
    sub new ($class, $payload = undef) {
        $new_calls++;
        die "Fake::AlwaysFails::Component deliberately always dies\n" if defined $payload;
        return bless {}, $class;
    }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir} };
    }
}

package Fake::Versioned::Component v1.5.0 {
    # Declares a real $VERSION the ordinary way -- used to exercise
    # min_version's build-time and open-time UNIVERSAL::VERSION checks.
    sub new ($class, $payload = undef) { return bless { payload => $payload }, $class; }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir} };
    }
    sub greet ($self) {
        return { success => 1, message => 'hello from Versioned' };
    }
}

package Fake::Healable::Component {
    # new() dies while $should_fail is true, succeeds once flipped false
    # -- used to exercise UnavailableComponent's revalidate_after lazy
    # self-healing. Bare build-time new() (no payload) always succeeds.
    our $should_fail = 1;
    our $new_calls   = 0;
    sub new ($class, $payload = undef) {
        $new_calls++;
        die "Fake::Healable::Component deliberately fails for now\n"
            if defined $payload && $should_fail;
        return bless { payload => $payload }, $class;
    }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir} };
    }
    sub greet ($self) {
        return { success => 1, message => 'hello from Healable' };
    }
}

# Pretend these fake packages are already-loaded modules at
# Fake/Good/Component.pm etc, so the generic loop's require() finds them
# already satisfied in %INC instead of trying to load a file from disk.
$INC{'Fake/Good/Component.pm'}          = 1;
$INC{'Fake/BuildFails/Component.pm'}    = 1;
$INC{'Fake/RuntimeFails/Component.pm'}  = 1;
$INC{'Fake/RetrySucceeds/Component.pm'} = 1;
$INC{'Fake/AlwaysFails/Component.pm'}   = 1;
$INC{'Fake/Versioned/Component.pm'}     = 1;
$INC{'Fake/Healable/Component.pm'}      = 1;

# ==============================================================================
# build_desk() / open_desk() -- the generic components mechanism
# ==============================================================================

sub base_desk_config ($desk_dir, $components) {
    return {
        base_dir   => $desk_dir,
        auth       => { backend => 'pwd' },
        sessions   => { backend => 'database' },
        users      => { backend => 'database', include_standard_fields => [] },
        components => $components,
    };
}

subtest 'required component loads successfully' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            fakegood => { class => 'Fake::Good::Component', dir => 'fakegood' },
        })
    );
    ok $build->{success}, 'build_desk succeeds with a components block';
    is $build->{config}{components}{fakegood}{class}, 'Fake::Good::Component', 'class recorded';
    is $build->{config}{components}{fakegood}{optional}, 0, 'optional defaults to false';
    ok $build->{config}{components}{fakegood}{payload}{success}, 'setup() payload recorded';

    # Confirm the resolved payload was persisted verbatim into
    # concierge.conf at build time (not recomputed at open_desk() time).
    my $conf_file = File::Spec->catfile($desk_dir, 'concierge.conf');
    open my $fh, '<', $conf_file or die "Cannot read $conf_file: $!";
    local $/;
    my $saved = decode_json(<$fh>);
    close $fh;
    is $saved->{components}{fakegood}{class}, 'Fake::Good::Component',
        'components.<name>.class persisted to concierge.conf';
    is $saved->{components}{fakegood}{payload}{greeting}, 'hello',
        'components.<name>.payload persisted verbatim from setup()';

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds';
    isa_ok $open->{concierge}{fakegood}, ['Fake::Good::Component'], 'component instantiated';
    is $open->{concierge}->fakegood->greet, { success => 1, message => 'hello' },
        'generic accessor installed and component method callable';
};

subtest 'setup() failure always fails the whole build, even if optional' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            broken => { class => 'Fake::BuildFails::Component', dir => 'broken', optional => 1 },
        })
    );
    ok !$build->{success}, 'build fails when a component setup() fails';
    like $build->{message}, qr/broken/, 'error message names the failing component';
};

subtest 'required component failing at open_desk() time croaks' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => { class => 'Fake::RuntimeFails::Component', dir => 'flaky' },
        })
    );
    ok $build->{success}, 'build succeeds (setup() succeeds at build time)';

    like dies { Concierge->open_desk($desk_dir) },
        qr/Failed to load required component 'flaky'/,
        'open_desk croaks for a required component whose new() fails';
};

subtest 'optional component failing at open_desk() time substitutes UnavailableComponent' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => { class => 'Fake::RuntimeFails::Component', dir => 'flaky', optional => 1 },
        })
    );
    ok $build->{success}, 'build succeeds';
    is $build->{config}{components}{flaky}{optional}, 1, 'optional flag recorded as true';

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk still succeeds overall';
    isa_ok $open->{concierge}{flaky}, ['Concierge::Desk::UnavailableComponent'],
        'failed optional component substituted with UnavailableComponent';

    my $result = $open->{concierge}->flaky->whatever_method_name('arg');
    ok !$result->{success}, 'calling any method on the stand-in returns a failure hashref';
    like $result->{message}, qr/unavailable/i, 'message explains the component is unavailable';

    ok $open->{warnings}, 'open_desk records a warning for the unavailable optional component';
    like $open->{warnings}[0], qr/flaky.*unavailable/i,
        'warning names the component and reason, visible without calling any of its methods';
};

subtest 'optional component: retry_attempts succeeds after transient failures' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);
    $Fake::RetrySucceeds::Component::new_calls  = 0;
    $Fake::RetrySucceeds::Component::fail_until = 0;

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => {
                class => 'Fake::RetrySucceeds::Component', dir => 'flaky',
                optional => 1, retry_attempts => 2,   # 2 retries => 3 total attempts
            },
        })
    );
    ok $build->{success}, 'build succeeds' or diag $build->{message};

    $Fake::RetrySucceeds::Component::new_calls  = 0;   # isolate open_desk()'s own effect
    $Fake::RetrySucceeds::Component::fail_until = 2;   # dies on attempts 1 and 2, succeeds on 3

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds overall';
    isa_ok $open->{concierge}{flaky}, ['Fake::RetrySucceeds::Component'],
        'the real component is installed once a retried attempt succeeds';
    is $Fake::RetrySucceeds::Component::new_calls, 3, 'new() was attempted 3 times before succeeding';
    ok !$open->{warnings}, 'no warning recorded once the retried component ultimately succeeds';
};

subtest 'optional component: retry_attempts exhausted falls back to UnavailableComponent' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => {
                class => 'Fake::AlwaysFails::Component', dir => 'flaky',
                optional => 1, retry_attempts => 2,   # 2 retries => 3 total attempts
            },
        })
    );
    ok $build->{success}, 'build succeeds' or diag $build->{message};

    $Fake::AlwaysFails::Component::new_calls = 0;   # isolate open_desk()'s own effect

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk still succeeds overall';
    isa_ok $open->{concierge}{flaky}, ['Concierge::Desk::UnavailableComponent'],
        'falls back to UnavailableComponent once all retries are exhausted';
    is $Fake::AlwaysFails::Component::new_calls, 3,
        'new() was attempted exactly 1 + retry_attempts times, no more and no fewer';
    ok $open->{warnings}, 'open_desk records a warning for the unavailable component';
    like $open->{warnings}[0], qr/flaky.*unavailable/i, 'warning names the component and reason';
};

subtest 'optional component: retry_attempts omitted means exactly one attempt (unchanged default)' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => { class => 'Fake::AlwaysFails::Component', dir => 'flaky', optional => 1 },
        })
    );
    ok $build->{success}, 'build succeeds' or diag $build->{message};

    $Fake::AlwaysFails::Component::new_calls = 0;

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk still succeeds overall';
    is $Fake::AlwaysFails::Component::new_calls, 1,
        'no retry_attempts configured means exactly one attempt, same as before this feature existed';
};

subtest 'accessor_name overrides the reachable name, falling back to components.$name when absent' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            fakegood => {
                class => 'Fake::Good::Component', dir => 'fakegood',
                accessor_name => 'wellness',
            },
        })
    );
    ok $build->{success}, 'build succeeds' or diag $build->{message};
    is $build->{config}{components}{fakegood}{accessor_name}, 'wellness',
        'accessor_name recorded under the original components.$name key';

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds';
    isa_ok $open->{concierge}{wellness}, ['Fake::Good::Component'],
        'component is attached under accessor_name, not the config key';
    ok !exists $open->{concierge}{fakegood},
        'the original components.$name config key is not also used as a hash slot';
    is $open->{concierge}->wellness->greet, { success => 1, message => 'hello' },
        'accessor method installed under accessor_name and callable';
};

subtest 'accessor_name collision across two components fails the build with a clear message' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            fakegood  => { class => 'Fake::Good::Component', dir => 'fakegood',  accessor_name => 'shared' },
            fakegood2 => { class => 'Fake::Good::Component', dir => 'fakegood2', accessor_name => 'shared' },
        })
    );
    ok !$build->{success}, 'build fails when two components resolve to the same accessor';
    like $build->{message}, qr/shared/, 'error message names the colliding accessor';
};

# ==============================================================================
# Concierge::Desk::UnavailableComponent -- direct tests
# ==============================================================================

subtest 'Concierge::Desk::UnavailableComponent' => sub {
    my $comp = Concierge::Desk::UnavailableComponent->new(
        name => 'widgets', reason => "connection refused",
    );
    isa_ok $comp, ['Concierge::Desk::UnavailableComponent'];

    my $r1 = $comp->some_arbitrary_method(1, 2, 3);
    ok !$r1->{success}, 'AUTOLOAD returns a failure hashref for any called method';
    like $r1->{message}, qr/widgets.*unavailable.*connection refused/s,
        'message includes the component name and the failure reason';

    my $r2 = $comp->another_method;
    ok !$r2->{success}, 'AUTOLOAD works for a second, different method name';

    ok !$comp->can('some_arbitrary_method'),
        'can() does NOT report true for AUTOLOAD-handled methods (documented probe caveat)';

    ok lives { undef $comp },
        'own DESTROY runs cleanly at teardown instead of falling through to AUTOLOAD';
};

subtest 'Concierge::Desk::UnavailableComponent falls back when name/reason are omitted' => sub {
    # Every production call site always passes both name and reason, but
    # the constructor is public -- a caller (or a future call site) that
    # omits either argument should still get a sensible message rather
    # than "Component '' unavailable: ".
    my $comp = Concierge::Desk::UnavailableComponent->new;

    my $result = $comp->whatever;
    ok !$result->{success}, 'AUTOLOAD still returns a failure hashref';
    like $result->{message}, qr/\(unknown\)/, 'falls back to (unknown) for a missing name';
    like $result->{message}, qr/\(unknown reason\)/, 'falls back to (unknown reason) for a missing reason';
};

# ==============================================================================
# min_version
# ==============================================================================

subtest 'min_version: build and open succeed when the installed version satisfies it' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            versioned => {
                class => 'Fake::Versioned::Component', dir => 'versioned',
                min_version => 'v1.0.0',
            },
        })
    );
    ok $build->{success}, 'build succeeds when min_version is satisfied' or diag $build->{message};

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds';
    isa_ok $open->{concierge}{versioned}, ['Fake::Versioned::Component'],
        'real component installed, version requirement satisfied';
};

subtest 'min_version: build fails immediately, even if optional, when the installed version is too low' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            versioned => {
                class => 'Fake::Versioned::Component', dir => 'versioned',
                optional => 1, min_version => 'v9.0.0',
            },
        })
    );
    ok !$build->{success}, 'build fails when min_version is not satisfied';
    like $build->{message}, qr/versioned.*version/is,
        'error message names the component and the version problem';
};

subtest 'min_version: re-checked at open_desk() time independently of build time' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            versioned => {
                class => 'Fake::Versioned::Component', dir => 'versioned',
                optional => 1, min_version => 'v1.0.0',
            },
        })
    );
    ok $build->{success}, 'build succeeds while the version still satisfies min_version'
        or diag $build->{message};

    # Simulate the installed module having been downgraded since the
    # build -- min_version is re-checked at open_desk() time
    # independently, not just trusted from the build-time pass.
    local $Fake::Versioned::Component::VERSION = 'v0.1.0';

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk still succeeds overall';
    isa_ok $open->{concierge}{versioned}, ['Concierge::Desk::UnavailableComponent'],
        'falls back to UnavailableComponent when the open-time version check fails';
    ok $open->{warnings}, 'open_desk records a warning for the version mismatch';
    like $open->{warnings}[0], qr/versioned.*unavailable/i, 'warning names the component';
};

# ==============================================================================
# revalidate_after
# ==============================================================================

subtest 'revalidate_after requires optional' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => { class => 'Fake::Healable::Component', dir => 'flaky', revalidate_after => 30 },
        })
    );
    ok !$build->{success}, 'build fails when revalidate_after is set without optional';
    like $build->{message}, qr/flaky.*revalidate_after.*optional/is,
        'error message names the component and explains the requirement';
};

subtest 'revalidate_after: a later call lazily heals an UnavailableComponent, then stays healed' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);
    $Fake::Healable::Component::should_fail = 1;

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => {
                class => 'Fake::Healable::Component', dir => 'flaky',
                optional => 1, revalidate_after => 0,
            },
        })
    );
    ok $build->{success}, 'build succeeds (bare build-time new() has no payload, so it always succeeds)'
        or diag $build->{message};

    $Fake::Healable::Component::new_calls = 0;   # isolate open_desk()'s own effect

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds overall';
    isa_ok $open->{concierge}{flaky}, ['Concierge::Desk::UnavailableComponent'],
        'component starts out unavailable';
    is $Fake::Healable::Component::new_calls, 1, 'one failed attempt at open_desk() time';

    # Let the underlying problem clear up *before* the next call --
    # revalidate_after => 0 means every call is eligible to re-attempt,
    # so the very next one both retries and succeeds.
    $Fake::Healable::Component::should_fail = 0;

    my $result1 = $open->{concierge}->flaky->greet;
    ok $result1->{success}, 'this call triggers a lazy re-attempt, which now succeeds';
    is $result1->{message}, 'hello from Healable', 'the call delegates to the newly-healed real component';
    is $Fake::Healable::Component::new_calls, 2, 'exactly one re-attempt was made, on this call';

    my $result2 = $open->{concierge}->flaky->greet;
    ok $result2->{success}, 'a second call still succeeds';
    is $Fake::Healable::Component::new_calls, 2,
        'no further construction attempts -- once healed, stays healed permanently';
};

subtest 'revalidate_after: no re-attempt before the interval elapses' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);
    $Fake::Healable::Component::should_fail = 1;

    my $build = Concierge::Desk::Setup::build_desk(
        base_desk_config($desk_dir, {
            flaky => {
                class => 'Fake::Healable::Component', dir => 'flaky',
                optional => 1, revalidate_after => 3600,
            },
        })
    );
    ok $build->{success}, 'build succeeds' or diag $build->{message};

    $Fake::Healable::Component::new_calls = 0;

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds overall';
    is $Fake::Healable::Component::new_calls, 1, 'one failed attempt at open_desk() time';

    # Even though the underlying problem has since cleared up, the
    # interval hasn't elapsed -- no re-attempt should be made.
    $Fake::Healable::Component::should_fail = 0;
    for (1 .. 3) {
        my $result = $open->{concierge}->flaky->greet;
        ok !$result->{success}, 'still reports unavailable -- the interval has not elapsed';
    }
    is $Fake::Healable::Component::new_calls, 1,
        'no additional construction attempts were made while the interval has not elapsed';
};

done_testing;
