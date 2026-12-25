package Test2::Tools::FastCheck::Runner;

use v5.36;

# Ported from src/check/runner/{assert,Tosser,RunnerIterator,PropertyRunner}.ts,
# src/check/runner/configuration/QualifiedParameters.ts,
# src/check/runner/reporter/{RunExecution,PluginSetupFailure}.ts and
# src/check/runner/utils/{PathWalker,PluginIntegration,AllCallbacksThenReturnRunner,RunnerIteratorBuilder}.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Global qw(read_configure_global read_installed_global_plugins);
use Test2::Tools::FastCheck::Precondition qw(is_precondition_failure);
use Test2::Tools::FastCheck::Property qw(is_property);
use Test2::Tools::FastCheck::Random;
use Test2::Tools::FastCheck::Random::XorShift128Plus;
use Test2::Tools::FastCheck::Reporter qw(default_reporter);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Stringify ();
use Test2::Tools::FastCheck::Util qw(INFINITY fail parse_options to_int32);
use Test2::Tools::FastCheck::Value;
use Time::HiRes ();

our @EXPORT_OK = qw(assert check GLOBAL_ONLY_PARAMETERS PARAMETERS);

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};
use constant PARAMETERS => qw(
    seed random_type num_runs max_skips_per_run path verbose examples end_on_failure
    no_default_plugins no_global_plugins plugins
);
use constant GLOBAL_ONLY_PARAMETERS => qw(base_size default_size_to_max_when_max_specified);

# ---------------------------------------------------------------------------
# Parameters
# ---------------------------------------------------------------------------

# Not relying on rand: Test2::V0 calls srand with the date of the day, and we do
# not want to alter the sequence seen by the tests.
sub _random_seed () {
    state $counter = 0;

    return to_int32(Test2::Tools::FastCheck::Stringify::hash(
        join ':',
        $$,
        Time::HiRes::time(),
        ++$counter,
        \my $address
    ));
}

sub _read_seed ($seed) {
    return _random_seed() unless defined $seed;
    fail("fc->assert expects seed to be a number, got '$seed'")
        unless $seed =~ /\A[-+]?[0-9.]+(?:[eE][-+]?[0-9]+)?\z/;

    my $seed32 = to_int32($seed + 0);
    return $seed32 if $seed == $seed32;

    return to_int32($seed32 ^ to_int32(($seed - $seed32) * 4294967296));
}

sub _qualified_parameters ($label, @args) {
    my $local  = parse_options($label, [PARAMETERS], \@args);
    my %params = (%{ read_configure_global() }, %$local);

    delete @params{ (GLOBAL_ONLY_PARAMETERS) };

    return {
        random_type =>
            sub ($seed) { Test2::Tools::FastCheck::Random::XorShift128Plus->new($seed) },
        num_runs           => 100,
        max_skips_per_run  => 100,
        path               => '',
        verbose            => 0,
        examples           => [],
        end_on_failure     => 0,
        no_default_plugins => 0,
        no_global_plugins  => 0,
        plugins            => [],
        %params,
        seed => _read_seed($params{seed}),
    };
}

# ---------------------------------------------------------------------------
# What happened so far
# ---------------------------------------------------------------------------

package Test2::Tools::FastCheck::Runner::Execution {
    sub new ($class, $verbosity, $max_skips) {
        my $root = [];

        return bless {
            verbosity     => $verbosity,
            max_skips     => $max_skips,
            root_trees    => $root,
            current_trees => $root,
            path          => undef,
            value         => undef,
            failure       => undef,
            num_skips     => 0,
            num_successes => 0,
            interrupted   => 0,
        }, $class;
    }

    sub _append ($self, $status, $value) {
        my $tree = { status => $status, value => $value, children => [] };
        push @{ $self->{current_trees} }, $tree;
        return $tree;
    }

    sub fail ($self, $value, $id, $failure) {
        $self->{current_trees} = $self->_append(failure => $value)->{children}
            if $self->{verbosity} >= 1;
        $self->{path}               = defined $self->{path} ? "$self->{path}:$id" : "$id";
        @$self{ qw(value failure) } = ($value, $failure);
        return;
    }

    sub skip ($self, $value) {
        $self->_append(skipped => $value) if $self->{verbosity} >= 2;
        $self->{interrupted} = 1
            if !defined $self->{path} && ++$self->{num_skips} > $self->{max_skips};
        return;
    }

    sub success ($self, $value) {
        $self->_append(success => $value) if $self->{verbosity} >= 2;
        ++$self->{num_successes} unless defined $self->{path};
        return;
    }

    sub interrupt ($self) {
        $self->{interrupted} = 1;
        return;
    }

    sub _failures ($self) {
        my @failures;
        my $cursor = $self->{root_trees};

        while (@$cursor && $cursor->[-1]{status} eq 'failure') {
            push @failures, $cursor->[-1]{value};
            $cursor = $cursor->[-1]{children};
        }

        return \@failures;
    }

    sub merge_paths ($offset_path, $path) {
        return $path if $offset_path eq '';

        my @offset_items = split /:/, $offset_path;
        my @items        = split /:/, $path;
        my $middle       = pop(@offset_items) + shift(@items);

        return join ':', @offset_items, $middle, @items;
    }

    sub to_run_details ($self, $params) {
        my $has_failed           = defined $self->{path};
        my $has_skipped_too_many =
            $self->{interrupted} && $self->{num_skips} > $self->{max_skips};

        my @path                = $has_failed ? split(/:/, $self->{path}) : ();
        my $num_runs            = $has_failed ? $path[0] + 1 - $self->{num_skips} : $self->{num_successes};
        my $counterexample_path = $has_failed ? merge_paths($params->{path}, $self->{path}) : undef;

        return {
            failed              => $has_failed || $has_skipped_too_many ? 1 : 0,
            interrupted         => $self->{interrupted},
            num_runs            => $num_runs,
            num_skips           => $self->{num_skips},
            num_shrinks         => $has_failed ? $#path : 0,
            seed                => $params->{seed},
            counterexample      => $self->{value},
            counterexample_path => $counterexample_path,
            error_instance      => $has_failed ? $self->{failure}{error} : undef,
            failures            => $self->_failures,
            execution_summary   => $self->{root_trees},
            verbose             => $self->{verbosity},
            run_configuration   => $params,
        };
    }
}

# ---------------------------------------------------------------------------
# Values to be executed
# ---------------------------------------------------------------------------

# Producers of values: the values that will be ignored do not have to be generated
sub _lazy_toss ($generate, $params) {
    my @examples = @{ $params->{examples} };
    my $rng      = $params->{random_type}->($params->{seed});
    my $run_id   = 0;

    return Stream->new(sub {
        if (@examples) {
            my $example = shift @examples;
            return sub { Value->new($example) };
        }

        $rng->jump;
        my $id = $run_id++;

        return sub { $generate->(Test2::Tools::FastCheck::Random->new($rng), $id) };
    });
}

sub _path_walk ($path, $producers, $shrink) {
    my @segments = split /:/, $path, -1;
    /\A[0-9]+\z/ || fail("Unable to replay, got invalid path=$path") for @segments;

    my $values = $producers->drop(shift @segments)->map(sub ($producer) { $producer->() });

    for my $segment (@segments) {
        my $value_to_shrink = $values->next // fail("Unable to replay, got wrong path=$path");
        $values = $shrink->($value_to_shrink)->drop($segment);
    }

    return $values;
}

sub _execute ($property, $generate, $run, $params) {
    my $shrink = sub ($value) { $property->shrink($value) };
    my $path   = $params->{path};
    my $values = _lazy_toss($generate, $params);

    $values = $path eq ''
        ? $values->map(sub ($producer) { $producer->() })
        : _path_walk($path, $values, $shrink);

    my $max_runs  = $path =~ /:/ ? INFINITY : $params->{num_runs};
    my $execution = Test2::Tools::FastCheck::Runner::Execution->new(
        $params->{verbose},
        $params->{num_runs} * $params->{max_skips_per_run}
    );

    my $is_shrinking = !!0;
    my $index        = -1;

    until ($execution->{interrupted} || !$is_shrinking && $execution->{num_successes} >= $max_runs) {
        my $value = $values->next // last;
        ++$index;

        my $result = $run->($value->value_);

        if (!defined $result) {
            $execution->success($value->value_);
        } elsif (is_precondition_failure($result)) {
            $result->interrupt_execution ? $execution->interrupt : $execution->skip($value->value_);
        } else {
            $execution->fail($value->value_, $index, $result);
            $index        = -1;
            $is_shrinking = !!1;
            $values       = $params->{end_on_failure} ? Stream->nil : $shrink->($value);
        }
    }

    return $execution->to_run_details($params);
}

# ---------------------------------------------------------------------------
# Plugins: sub ($index, $store) { return { before_all, decorate_generate,
#   decorate_run, on_all_runs_complete, after_all } }
# ---------------------------------------------------------------------------

sub _instantiate_plugins ($params) {
    my @plugins = @{ $params->{plugins} };

    if (!$params->{no_global_plugins}) {
        @plugins = (
            read_installed_global_plugins('pre'),
            @plugins,
            read_installed_global_plugins('post')
        );
    }

    push @plugins, default_reporter() unless $params->{no_default_plugins};
    my %store;
    my $index = 0;

    return map { $_->($index++, \%store) } @plugins;
}

# Calls all of them, then dies with the first error if any
sub _run_all_callbacks (@callbacks) {
    my @errors;

    for my $callback (grep { defined } @callbacks) {
        local $@;
        eval {
            $callback->();
            1;
        } or push @errors, $@;
    }

    die $errors[0] if @errors;

    return;
}

sub _complete ($plugins, $details) {
    _run_all_callbacks(
        (
            map {
                my $callback = $_->{on_all_runs_complete};
                $callback ? sub { $callback->($details) } : ()
            } @$plugins
        ),
        (map { $_->{after_all} } reverse @$plugins),
    );

    return $details;
}

sub _run_property ($label, $property, @args) {
    fail("$label expects to receive a property, built by fc->property")
        unless is_property($property);

    my $params  = _qualified_parameters($label, @args);
    my @plugins = _instantiate_plugins($params);

    {
        local $@;
        eval {
            _run_all_callbacks(map { $_->{before_all} } @plugins);
            1;
        }
            or return _complete(\@plugins, _plugin_setup_failure($params, $@));
    }

    my $generate = sub ($mrng, $run_id) { $property->generate($mrng, $run_id) };
    my $run      = sub ($value) { $property->run($value) };

    for my $plugin (reverse @plugins) {
        $generate = $plugin->{decorate_generate}->($generate) if $plugin->{decorate_generate};
        $run      = $plugin->{decorate_run}->($run) if $plugin->{decorate_run};
    }

    return _complete(\@plugins, _execute($property, $generate, $run, $params));
}

sub _plugin_setup_failure ($params, $error) {
    return {
        failed              => 1,
        interrupted         => 0,
        num_runs            => 0,
        num_skips           => 0,
        num_shrinks         => 0,
        seed                => $params->{seed},
        counterexample      => undef,
        counterexample_path => undef,
        error_instance      => $error,
        failures            => [],
        execution_summary   => [],
        verbose             => $params->{verbose},
        run_configuration   => $params,
    };
}

# Dies whenever the property fails
sub assert ($property, @args) {
    _run_property('fc->assert', $property, @args);
    return;
}

# Same as assert, but returns the details of the execution instead of dying
sub check ($property, @args) {
    my $params = parse_options('fc->check', [PARAMETERS], \@args);
    return _run_property('fc->check', $property, { %$params, no_default_plugins => 1 });
}

1;
