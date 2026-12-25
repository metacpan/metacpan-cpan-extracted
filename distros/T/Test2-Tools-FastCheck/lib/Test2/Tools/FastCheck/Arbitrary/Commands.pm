package Test2::Tools::FastCheck::Arbitrary::Commands;

use v5.36;

# Ported from src/arbitrary/commands.ts, src/arbitrary/_internals/CommandsArbitrary.ts,
# src/check/model/{ModelRunner,ReplayPath}.ts and
# src/check/model/commands/{CommandWrapper,CommandsIterable,ScheduledCommand}.ts
#
# A command is an object with the methods:
#   check($model)         can it be executed given the current state of the model?
#   run($model, $real)    executes it on both sides, dies in case of a mismatch
#   to_string             how to print it, optional
#
# check and run may return something awaitable when executed by async_model_run and
# scheduled_model_run.

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary::Frequency qw(oneof);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(restricted_integer);
use Test2::Tools::FastCheck::Awaitable qw(is_awaitable run_steps);
use Test2::Tools::FastCheck::Size qw(MAX_LENGTH_UPPER_BOUND max_generated_length_from_size);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(fail parse_options);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(async_model_run commands model_run scheduled_model_run);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};
use constant ReplayPath => 'Test2::Tools::FastCheck::ReplayPath';

sub commands ($command_arbs, @args) {
    fail('fc->commands expects an array reference of arbitraries')
        unless ref $command_arbs eq 'ARRAY';

    my $c = parse_options(
        'fc->commands',
        [ qw(size max_commands disable_replay_log replay_path) ],
        \@args
    );

    my $max           = $c->{max_commands} // MAX_LENGTH_UPPER_BOUND;
    my $max_generated =
        max_generated_length_from_size($c->{size}, 0, $max, defined $c->{max_commands});

    return bless {
        source_replay_path => $c->{replay_path},
        disable_replay_log => $c->{disable_replay_log},
        one_command_arb    => oneof(@$command_arbs)
            ->map(sub ($command) { Test2::Tools::FastCheck::CommandWrapper->new($command) }),
        length_arb           => restricted_integer(0, $max_generated, $max),
        replay_path          => [],
        replay_path_position => 0,
    }, __PACKAGE__;
}

# Runs the commands against the model and the real system.
# $setup returns { model => ..., real => ... }
sub model_run ($setup, $commands) {
    my ($model, $real) = @{ _not_awaitable(scalar $setup->()) }{ qw(model real) };

    for my $command ($commands->commands) {
        _not_awaitable(scalar $command->run($model, $real))
            if _not_awaitable(scalar $command->check($model));
    }

    return;
}

# Something awaitable is true, and says nothing if the command fails later
sub _not_awaitable ($value) {
    fail('fc->model_run cannot wait for asynchronous commands, use fc->async_model_run')
        if is_awaitable($value);
    return $value;
}

# The steps for run_steps. $call->($name, $command, $code) executes a method of a command.
sub _steps_of ($setup, $commands, $call) {
    my ($model, $real);

    return (
        $setup,
        sub ($context) {
            ($model, $real) = @$context{ qw(model real) };
            return;
        },
        (
            map {
                my $command = $_;

                (
                    sub (@) { $call->(check => $command, sub { $command->check($model) }) },
                    sub ($can_run = undef) {
                        return unless $can_run;
                        return $call->(run => $command, sub { $command->run($model, $real) });
                    },
                )
            } $commands->commands
        ),
        sub (@) { return },
    );
}

# Same as model_run, for commands and a setup returning something awaitable
sub async_model_run ($setup, $commands, @args) {
    my $c = parse_options('fc->async_model_run', ['future_class'], \@args);
    return run_steps($c->{future_class},
        _steps_of($setup, $commands, sub ($name, $command, $code) { $code->() }));
}

# Same as async_model_run, but the scheduler may release other tasks before each call to a command
sub scheduled_model_run ($scheduler, $setup, $commands) {
    my $call = sub ($name, $command, $code) {
        my $result;

        # The result is not part of the log
        my $builder = sub {
            return run_steps(
                $scheduler->kind,
                $code,
                sub ($value = undef) {
                    $result = $value;
                    return;
                }
            );
        };

        my $task = $scheduler->schedule_call("$name\@" . $command->to_string, $builder);
        return run_steps($scheduler->kind, sub { $task }, sub (@) { $result });
    };

    my $start = $scheduler->schedule(undef, 'startModel');
    my $run = run_steps(
        $scheduler->kind,
        sub {
            my ($first, @steps) = _steps_of($setup, $commands, $call);
            my $context = $first->();
            return run_steps($scheduler->kind, sub { $start }, sub (@) { $context }, @steps);
        }
    );

    return run_steps(
        $scheduler->kind,
        sub { $scheduler->wait_for($run) },
        sub (@) { $scheduler->wait_idle },
        sub (@) { return }
    );
}

sub _metadata_for_replay ($self) {
    return '' if $self->{disable_replay_log};
    return 'replay_path=>"' . ReplayPath->stringify(@{ $self->{replay_path} }) . '"';
}

sub _build_value_for ($self, $items, $shrunk_once) {
    my $commands = Test2::Tools::FastCheck::Commands->new(
        [ map { $_->value_ } @$items ],
        sub { $self->_metadata_for_replay }
    );

    return Value->new($commands, { shrunk_once => $shrunk_once, items => $items });
}

sub generate ($self, $mrng, $bias_factor) {
    my $size  = $self->{length_arb}->generate($mrng, undef)->value;
    my @items = map { $self->{one_command_arb}->generate($mrng, undef) } 1 .. $size;
    $self->{replay_path_position} = 0;
    return $self->_build_value_for(\@items, !!0);
}

sub can_shrink_without_context ($self, $value) { !!0 }

# Commands that have not been executed are useless: drop them
sub _filter_on_execution ($self, @items) {
    push @{ $self->{replay_path} }, map { $_->value_->has_ran } @items;
    return grep { $_->value_->has_ran } @items;
}

sub _filter_on_replay ($self, @items) {
    return map {
        my $state = $self->{replay_path}[ $self->{replay_path_position} + $_ ];
        die "Too short replay_path\n" unless defined $state;
        die "Mismatch between replay_path and real execution\n"
            if !$state && $items[$_]->value_->has_ran;
        $state ? $items[$_] : ();
    } 0 .. $#items;
}

sub _filter_for_shrink ($self, @raw_items) {
    if ($self->{replay_path_position} == 0) {
        $self->{replay_path} =
            defined $self->{source_replay_path}
            ? [ ReplayPath->parse($self->{source_replay_path}) ]
            : [];
    }

    my @items =
        $self->{replay_path_position} < @{ $self->{replay_path} }
        ? $self->_filter_on_replay(@raw_items)
        : $self->_filter_on_execution(@raw_items);

    $self->{replay_path_position} += @raw_items;
    return @items;
}

sub shrink ($self, $value, $context) {
    return Stream->nil unless defined $context;

    my @items = $self->_filter_for_shrink(@{ $context->{items} });
    return Stream->nil unless @items;

    # Streams of array references of items
    my @streams = $context->{shrunk_once} ? () : Stream->of([]);

    # Keep the first items and the last one, and shrink how many are kept in-between
    for my $num_to_keep (0 .. $#items) {
        push @streams, Stream->lazy(sub {
            my @fixed_start = @items[ 0 .. $num_to_keep - 1 ];
            $self->{length_arb}->shrink($#items - $num_to_keep, undef)
                 ->map(sub ($l) { [ @fixed_start, @items[ @items - ($l->value + 1) .. $#items ] ] });
        });
    }

    for my $item_at (0 .. $#items) {
        push @streams, Stream->lazy(sub {
            $self->{one_command_arb}
                 ->shrink($items[$item_at]->value_, $items[$item_at]->context)
                 ->map(sub ($v) { [ @items[ 0 .. $item_at - 1 ], $v, @items[ $item_at + 1 .. $#items ] ] });
        });
    }

    return Stream->join_all(@streams)->map(sub ($shrinkables) {
        $self->_build_value_for(
            [ map { Value->new($_->value_->clone, $_->context) } @$shrinkables ],
            !!1
        );
    });
}

# The value received by the property
package Test2::Tools::FastCheck::Commands;

use overload '""' => sub ($self, @) { $self->FC_TO_STRING }, 'bool' => sub { 1 }, fallback => 1;

sub new ($class, $commands, $metadata_for_replay) {
    return bless { commands => $commands, metadata_for_replay => $metadata_for_replay }, $class;
}

sub commands ($self) { @{ $self->{commands} } }

sub FC_CLONE ($self) {
    return (ref $self)->new([ map { $_->clone } $self->commands ], $self->{metadata_for_replay});
}

sub FC_TO_STRING ($self) {
    my $commands = join ',', map { $_->to_string } grep { $_->has_ran } $self->commands;
    my $metadata = $self->{metadata_for_replay}->();
    return length $metadata ? "$commands /*$metadata*/" : $commands;
}

# Knows whether or not the command has been executed
package Test2::Tools::FastCheck::CommandWrapper;

use Test2::Tools::FastCheck::Stringify qw(has_to_string_method stringify);
use Test2::Tools::FastCheck::Value qw(clone_if_needed);

sub new ($class, $command) { bless { command => $command, has_ran => !!0 }, $class }

sub has_ran ($self) { $self->{has_ran} }

sub command ($self) { $self->{command} }

sub check ($self, $model) { $self->{command}->check($model) }

sub run ($self, $model, $real) {
    $self->{has_ran} = !!1;
    $self->{command}->run($model, $real);
}

sub clone ($self) { (ref $self)->new(clone_if_needed($self->{command})) }

sub to_string ($self) {
    my $command = $self->{command};
    return $command->to_string if !has_to_string_method($command) && $command->can('to_string');
    return stringify($command);
}

sub FC_TO_STRING ($self) { $self->to_string }

# Which commands have been executed, in a compact form: "<counts>:<changes>"
package Test2::Tools::FastCheck::ReplayPath;

my @BASE64       = ('A' .. 'Z', 'a' .. 'z', (map { "$_" } 0 .. 9), '+', '/');
my %BASE64_INDEX = map { $BASE64[$_] => $_ } 0 .. $#BASE64;

sub parse ($class, $string) {
    my ($counts, $changes) = split /:/, $string, 2;
    my @changes = map {
        my $n = $BASE64_INDEX{$_} // die "Invalid replay_path: $string\n";
        map { ($n >> $_) & 1 } 0 .. 5;
    } split //, $changes // '';

    return map {
        my $value = !!shift @changes;
        ($value) x (($BASE64_INDEX{$_} // die "Invalid replay_path: $string\n") + 1)
    }
    split //, $counts // '';
}

sub stringify ($class, @replay_path) {
    my @occurrences;    # [ value, count ]

    for my $value (map { $_ ? 1 : 0 } @replay_path) {
        if (@occurrences && $occurrences[-1][1] != 64 && $occurrences[-1][0] == $value) {
            ++$occurrences[-1][1];
        } else {
            push @occurrences, [ $value, 1 ];
        }
    }

    my $counts  = join '', map { $BASE64[ $_->[1] - 1 ] } @occurrences;
    my $changes = '';

    while (my @chunk = splice @occurrences, 0, 6) {
        my $n = 0;
        $n        = ($n << 1) + $_->[0] for reverse @chunk;
        $changes .= $BASE64[$n];
    }

    return "$counts:$changes";
}

1;
