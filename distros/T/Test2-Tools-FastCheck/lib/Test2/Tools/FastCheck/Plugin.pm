package Test2::Tools::FastCheck::Plugin;

use v5.36;

# Ported from src/check/plugin/{LifeCycle,EqualValues}Plugins.ts and
# src/check/plugin/{Unbiased,InterruptAfterTimeLimit,Timeout,RunCollector}Plugin.ts

use Exporter 'import';
use Scalar::Util qw(refaddr);
use Test2::Tools::FastCheck::Awaitable qw(wait_if_needed with_time_limit);
use Test2::Tools::FastCheck::Precondition qw(is_precondition_failure);
use Test2::Tools::FastCheck::Reporter qw(build_error_message);
use Test2::Tools::FastCheck::Stringify qw(stringify);
use Test2::Tools::FastCheck::Util qw(parse_options);
use Time::HiRes ();

our @EXPORT_OK = qw(before_each after_each unbiased ignore_equal_values skip_equal_values
    interrupt_after_time_limit timeout run_collector);

sub _now_ms () { 1000 * Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) }

# ---------------------------------------------------------------------------
# before_each and after_each. Consecutive ones are merged into a single decorator.
# ---------------------------------------------------------------------------

sub _run_with_hooks ($hooks, $nested_run, $value) {
    my (@afters, $result);

    {
        local $@;

        my $ok = eval {
            for my $hook (@{ $hooks->{before} }) {
                my $teardown = wait_if_needed(scalar $hook->{code}->());
                push @afters, { index => $hook->{index}, code => $teardown }
                    if ref $teardown eq 'CODE';
            }

            1;
        };

        $result = { error => $@ } unless $ok;
    }

    $result = $nested_run->($value) unless defined $result;

    for my $hook (reverse sort { $a->{index} <=> $b->{index} } @afters, @{ $hooks->{after} }) {
        local $@;
        eval {
            wait_if_needed(scalar $hook->{code}->());
            1;
        } or $result = { error => $@ };
    }

    return $result;
}

sub _life_cycle_plugin ($kind, $code) {
    return sub ($index, $store) {
        my $hooks    = $store->{+__PACKAGE__};
        my $is_first = !$hooks || $hooks->{last_index} != $index - 1;

        $hooks = $store->{+__PACKAGE__} = { before => [], after => [] } if $is_first;
        $hooks->{last_index} = $index;
        push @{ $hooks->{$kind} }, { index => $index, code => $code };
        return {} unless $is_first;

        return {
            decorate_run => sub ($nested_run) {
                sub ($value) { _run_with_hooks($hooks, $nested_run, $value) }
            }
        };
    };
}

# The function may return another one, to be called after the run
sub before_each ($code) { _life_cycle_plugin(before => $code) }

sub after_each ($code) { _life_cycle_plugin(after => $code) }

# ---------------------------------------------------------------------------

sub unbiased () {
    return sub ($index, $store) {
        return {
            decorate_generate => sub ($nested_generate) {
                sub ($mrng, $run_id) { $nested_generate->($mrng, undef) }
            }
        };
    };
}

# ---------------------------------------------------------------------------
# Values already seen. The run may alter the value: it has to be printed twice.
# ---------------------------------------------------------------------------

sub _equal_values_plugin ($skip_runs) {
    return sub ($index, $store) {
        my %covered;    # string => { result } or { is_changing }
        return {
            decorate_run => sub ($nested_run) {
                return sub ($value) {
                    my $string = stringify($value);
                    my $case   = $covered{$string};

                    if ($case && !$case->{is_changing}) {
                        return $case->{result} if !$skip_runs || defined $case->{result};
                        return Test2::Tools::FastCheck::Precondition->new;
                    }

                    my $result       = $nested_run->($value);
                    my $string_after = stringify($value);

                    $covered{$string}       = { is_changing => 1 } if $string ne $string_after;
                    $covered{$string_after} = { result      => $result };

                    return $result;
                };
            },
        };
    };
}

sub ignore_equal_values () { _equal_values_plugin(!!0) }

sub skip_equal_values () { _equal_values_plugin(!!1) }

# ---------------------------------------------------------------------------
# Time limits. A run is only stopped in the middle when it waits for something awaitable.
# ---------------------------------------------------------------------------

sub interrupt_after_time_limit ($time_limit_ms, @args) {
    my $options = parse_options('fc->interrupt_after_time_limit', ['fail_on_interrupt'], \@args);

    return sub ($index, $store) {
        my ($limit, $was_interrupted);
        return {
            before_all   => sub { $limit = _now_ms() + $time_limit_ms },
            decorate_run => sub ($nested_run) {
                return sub ($value) {
                    my $interruption = Test2::Tools::FastCheck::Precondition->new(!!1);
                    my $remaining    = $limit - _now_ms();

                    my $result = $interruption;

                    $result = with_time_limit(
                        $remaining / 1000,
                        $interruption,
                        sub { $nested_run->($value) }
                    ) if $remaining > 0;

                    $was_interrupted = 1
                        if ref $result && refaddr($result) == refaddr($interruption);

                    return $result;
                };
            },
            on_all_runs_complete => sub ($details) {
                return if $details->{failed} || !$details->{interrupted} || !$was_interrupted;
                return if !$options->{fail_on_interrupt} && $details->{num_runs} != 0;
                my $message =
                    "Property interrupted after $details->{num_runs} tests\n{ seed => $details->{seed} }";
                die Test2::Tools::FastCheck::Failure->new(
                    build_error_message($details, $message),
                    $details
                );
            },
        };
    };
}

sub timeout ($time_ms) {
    return sub ($index, $store) {
        return {
            decorate_run => sub ($nested_run) {
                return sub ($value) {
                    my $start   = _now_ms();
                    my $failure = {
                        error => "Property timeout: exceeded limit of $time_ms milliseconds"
                    };
                    my $result =
                        with_time_limit($time_ms / 1000, $failure, sub { $nested_run->($value) });

                    return _now_ms() - $start < $time_ms ? $result : $failure;
                };
            },
        };
    };
}

# Collects the values having fulfilled the pre-conditions. Stops at the first failure.
sub run_collector ($on_collect, $run_predicate) {
    return sub ($index, $store) {
        return {
            decorate_run => sub ($nested_run) {
                return sub ($value) {
                    my $result = $run_predicate ? $nested_run->($value) : undef;
                    return $result if is_precondition_failure($result);
                    $on_collect->($value);
                    return
                        defined $result ? Test2::Tools::FastCheck::Precondition->new(!!1) : undef;
                };
            },
        };
    };
}

1;
