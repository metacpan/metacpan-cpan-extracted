package Local::RandomWalk;

# Makes up walks for dig and dig_m, takes them, and prints what each did. The
# walks depend only on the seed, so xt/random-walks.t can compare what one
# process prints with Data::Dig::XS and another without it.
#
# Each walk is made as Perl source, so a failure shows the code to run.
#
# Left out is what Data::Dig's and this module's POD say may differ: caller in a
# method, a method that leaves by last or next, and very deep nesting. So is a
# method written in C that dies itself, such as isa with no argument, whose
# error only Data::Dig's own walk adds the step to.

use strict;
use warnings;

use Data::Dumper ();
use IO::Handle   ();
use Scalar::Util qw(blessed dualvar reftype);
use Tie::Array ();
use Tie::Hash  ();

use Data::Dig ();

use Local::RandomWalk::Autoloaded;
use Local::RandomWalk::List;
use Local::RandomWalk::Node;
use Local::RandomWalk::OverloadsArray;
use Local::RandomWalk::TiedScalar;

my @NAMES = Local::RandomWalk::Node->FIELD_NAMES;

# Values that aren't containers. NODE, here and below, is replaced by the start
# of a new node
my @LEAVES = (
    'undef',              'undef',
    q{''},                q{'0'},
    '0',                  '7',
    '1.5',                q{'text'},
    q{"caf\x{e9}"},       q{"\x{263a}"},
    '*STDOUT',            '\*STDOUT',
    '\"text"',            'sub { 1 }',
    'qr/text/',           q{'Local::RandomWalk::Node'},
    q{'No::Such::Class'}, 'NODE )',
    'NODE )',             'NODE )',
    'Local::RandomWalk::Autoloaded->new',
);

my @HASH_KEYS = ( ( map {"'$_'"} @NAMES ), q{'0'}, q{'7'}, q{'-7'}, q{''}, q{"caf\x{e9}"}, q{"\x{263a}"}, q{'1.5'} );

# The source of each kind of container, around the values in it. One that is
# listed twice is made more often
my $NODE       = { before => 'NODE, ', after => ' )', keys => \@NAMES };
my $HASH       = { before => '{ ',     after => ' }', keys => \@HASH_KEYS };
my $ARRAY      = { before => '[ ',     after => ' ]' };
my @CONTAINERS = (
    $NODE,
    $NODE,
    $NODE,
    $NODE,
    $HASH,
    $HASH,
    $ARRAY,
    $ARRAY,
    { before => 'Local::RandomWalk::List->new( ',           after => ' )' },
    { before => 'Local::RandomWalk::OverloadsArray->new( ', after => ' )' },
    { before => 'tied_hash( ',                              after => ' )', keys => \@HASH_KEYS },
    { before => 'tied_array( ',                             after => ' )' },
    { before => 'with_tied_element( ',                      after => ' )' },
);

# Steps that no value asks for: each is unusual to at least some of them
my @ODD_STEPS = (
    'undef',                     '[]',
    '{}',                        q{''},
    '0',                         '1',
    '-1',                        q{'0'},
    q{'-1'},                     q{'-0'},
    q{'007'},                    q{"0\n"},
    '1.5',                       '-0.5',
    '1e15',                      '4294967296',
    '-2147483649',               '~0',
    q{'99999999999'},            q{'2147483648'},
    q{'1.5'},                    q{'0 but true'},
    q{' 1'},                     q{'+1'},
    q{dualvar( 1, 'first' )},    q{dualvar( 0, '1' )},
    q{dualvar( 0.5, '1' )},      'number_and_string(1)',
    q{string_and_number('1')},   q{upgraded('first')},
    q{upgraded('1')},            '!1',
    '!0',                        '*STDOUT',
    q{"\x{661}"},                q{'no_such_method'},
    q{'declared'},               q{'new'},
    q{"first\0"},                q{"caf\x{e9}"},
    q{"\x{263a}"},               q{'Local::RandomWalk::Node::first'},
    q{'No::Such::Class::first'}, q{"Local'RandomWalk'Node'first"},
);

# What is in $@ before a walk
my @CALLERS_ERRORS = ( q{''}, q{''}, 'undef', q{"an earlier error\n"}, '{ code => 404 }', '0' );

# The walk being taken. Its methods can free or change both
my $start;
my @steps;

Local::RandomWalk::Node->set_visitors(
    frees_start => sub {
        undef $start;
        my @reuses_memory = map { [$_] } 1 .. 20;
    },
    frees_steps => sub {
        @steps = ();
        my @reuses_memory = map {"reused $_"} 1 .. 20;
    },
    changes_steps => sub { $_ = 'fails' for @steps },
);

# Prints the backend, then two lines a walk: its source before it is taken, so
# that a crash shows which it was, and then what it did
sub print_walks {
    my ( $class, $seed, $walk_count ) = @_;

    # A crash loses what is buffered
    STDOUT->autoflush(1);

    srand $seed;

    print Data::Dig->backend, "\n";

    for my $walk_number ( 1 .. $walk_count ) {
        my ( $setup_source, $call_source ) = _make_walk($walk_number);

        print "$setup_source $call_source\n";
        print _take_walk( $walk_number, $call_source ), "\n";
    }

    return;
}

# Sets $start and @steps, and returns the source that did it and the source of
# the call
sub _make_walk {
    my ($walk_number) = @_;

    my $start_source = _make_start_source($walk_number);
    $start = _value_of($start_source);

    my $function_name = _one_of(qw(dig dig_m));
    my @step_sources  = _make_step_sources($function_name);

    my $setup_source
        = ( _chance(0.03) ? "tie \$start, 'Local::RandomWalk::TiedScalar', $start_source;" : "\$start = $start_source;" )
        . ' @steps = ( '
        . join( ', ', @step_sources ) . ' );';

    if ( @step_sources && _chance(0.03) ) {
        my $index = int rand @step_sources;
        $setup_source .= " \$steps[$index] = undef; tie \$steps[$index], 'Local::RandomWalk::TiedScalar', $step_sources[$index];";
    }

    # Built again, as reading a value to choose the steps can change it
    undef $start;
    @steps = ();
    my $lived = eval "$setup_source 1";    ## no critic (ProhibitStringyEval) here, where $start and @steps are in scope
    die "Can't run $setup_source: $@" if !$lived;
    Local::RandomWalk::Node->take_events($walk_number);

    # Steps from an array can be changed by a method, temporary ones are the
    # call's own, and literal ones are constants
    my $steps_source   = _one_of( '@steps', '@steps', '@{ [@steps] }', join ', ', @step_sources );
    my $call_source    = "Data::Dig::$function_name( \$start, $steps_source )";
    my $callers_error  = _one_of(@CALLERS_ERRORS);
    my $context_source = _one_of(
        "\@returned = $call_source;",
        "\$returned[0] = $call_source;",
        "$call_source;",

        # What is returned is a copy, so this changes nothing else
        "for my \$value ( $call_source ) { push \@returned, \$value; \$value = 'changed'; }",
    );

    return ( $setup_source, "\$\@ = $callers_error; $context_source" );
}

# A value with others in it, down to a random depth
sub _make_start_source {
    my ($walk_number) = @_;

    my $node_count = 0;
    my @sources    = map { _one_of(@LEAVES) } 1 .. 1 + int rand 8;

    # Each time round, puts up to three of them in a new container
    while ( @sources > 1 || _chance(0.3) ) {
        my @inside    = splice @sources, 0, 1 + int rand 3;
        my $container = _one_of(@CONTAINERS);

        # Perl 5.8 can't fetch a glob from a tied variable
        if ( $container->{before} =~ /tied/ ) {
            s/\A[*]/\\*/ for @inside;
        }

        if ( my $keys = $container->{keys} ) {
            @inside = map { _one_of(@$keys) . " => $_" } @inside;
        }

        push @sources, $container->{before} . join( ', ', @inside ) . $container->{after};
    }

    my $start_source = $sources[0];
    $start_source =~ s/\bNODE\b/"Local::RandomWalk::Node->new( 'walk $walk_number node " . ++$node_count . q{'}/ge;

    return $start_source;
}

# Mostly steps that can be taken, so that walks go on for a while
sub _make_step_sources {
    my ($function_name) = @_;

    my @step_sources;
    my $value       = $start;
    my $error_left  = 0;
    my @other_steps = ( 0, 1, q{'0'}, map {"'$_'"} Local::RandomWalk::Node->METHOD_NAMES );

    for ( 1 .. int rand 8 ) {
        my $step_source;

        if ( _chance(0.08) ) {
            $step_source = _one_of(@ODD_STEPS);
            $value       = undef;
        } elsif ( !ref $value ) {
            $step_source = _one_of(@other_steps);
        } else {
            ( $step_source, $value ) = _make_step_from( $value, $function_name );
        }

        # Data::Dig starts what is handed over to it with an empty $@, so a method
        # there doesn't see an error that one before the handover left
        last if $error_left && $step_source =~ /error_seen/;

        if ( $step_source =~ / sets_error | eval_fails /x ) {
            $error_left = 1;
        }

        push @step_sources, $step_source;
    }

    return @step_sources;
}

# The source of a step that can be taken from a reference, and what it gives, or
# undef if that isn't known
sub _make_step_from {
    my ( $value, $function_name ) = @_;

    my $step_source;
    my $next_value;

    my $is_node  = blessed $value             && $value->isa('Local::RandomWalk::Node');
    my $is_array = reftype($value) eq 'ARRAY' && ( !blessed $value || $function_name eq 'dig_m' );
    my $is_hash  = reftype($value) eq 'HASH'  && !blessed $value;

    if ($is_node) {
        my $name = _one_of( _chance(0.4) ? @NAMES : Local::RandomWalk::Node->METHOD_NAMES );

        $step_source = "'$name'";
        $next_value  = $value->returns_itself($name) ? $value : $value->{$name};

    } elsif ( $is_array && @$value ) {
        my $index       = int rand @$value;
        my $given_index = _chance(0.3) ? $index - @$value : $index;

        if ( _chance(0.9) ) {
            $step_source = _one_of( $given_index, "'$given_index'" );
            $next_value  = $value->[$index];
        } else {
            $step_source = _one_of(@ODD_STEPS);
        }

    } elsif ( $is_hash && %$value ) {
        my $key = _one_of( sort keys %$value );

        $step_source = $key =~ /\A-?[1-9]\z/ && _chance(0.5) ? $key : _format_string($key);
        $next_value  = $value->{$key};

    } else {
        $step_source = _one_of( q{'first'}, q{'itself'}, 0 );
    }

    return ( $step_source, $next_value );
}

# What the call did, on one line
sub _take_walk {
    my ( $walk_number, $call_source ) = @_;

    my @returned;
    my $error_after_walk;
    my @warnings;

    ## no critic (ProhibitStringyEval) the source is made above
    my $walk = eval qq{sub {\n#line 1 "walk"\n$call_source \$error_after_walk = \$\@; 1 }}
        or die "Can't compile $call_source: $@";

    my $lived = do {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my $walk_lived = eval { $walk->() };
        $walk_lived;
    };
    my $error = $@;

    # What was destroyed is compared, not when: after a handover, Data::Dig::XS
    # holds what the rest of the walk started from until it returns. After an
    # error, Carp can hold any of it for longer.
    my @events    = Local::RandomWalk::Node->take_events($walk_number);
    my @destroyed = $lived ? sort grep {/destroyed\z/} @events : ();
    my @called    = grep               { !/destroyed\z/ } @events;

    my %outcome = (
        ( $lived ? ( returned => \@returned, error_after_walk => $error_after_walk ) : ( died => $error ) ),
        called    => \@called,
        destroyed => \@destroyed,
        warnings  => \@warnings,
        start     => $start,
        steps     => \@steps,
    );

    my $formatted_outcome = join ', ', map { "$_: " . _format_value( $outcome{$_} ) } sort keys %outcome;

    # Not part of the next walk. Perl 5.14 warns when a glob is untied
    undef $start;
    untie $start;
    @steps = ();

    return $formatted_outcome;
}

sub _format_value {
    my ($value) = @_;

    my $dumper = Data::Dumper->new( [$value] );
    $dumper->Terse(1);
    $dumper->Indent(0);
    $dumper->Sortkeys(1);
    $dumper->Useqq(1);

    my $formatted_value = $dumper->Dump;
    $formatted_value =~ s/\b0x[0-9a-f]+/0x.../g;
    $formatted_value =~ s/\n/\\n/g;

    return $formatted_value;
}

# As Perl source
sub _format_string {
    my ($string) = @_;

    $string =~ s/([^ -~]|["\\\$\@])/sprintf '\x{%x}', ord $1/ge;

    return qq{"$string"};
}

sub _value_of {
    my ($source) = @_;

    ## no critic (ProhibitStringyEval) the source is made above
    my $value;
    my $lived = eval "\$value = do { $source }; 1";
    die "Can't make $source: $@" if !$lived;

    return $value;
}

sub _one_of {
    my @choices = @_;

    return $choices[ rand @choices ];
}

sub _chance {
    my ($probability) = @_;

    return rand() < $probability;
}

# ------------------------------------------------------------------------------
# Called from the source of a walk

## no critic (ProhibitTies) what the walks are about

sub tied_hash {
    my %fields = @_;

    tie my %tied, 'Tie::StdHash';
    %tied = %fields;

    return \%tied;
}

sub tied_array {
    my @values = @_;

    tie my @tied, 'Tie::StdArray';
    @tied = @values;

    return \@tied;
}

# A plain array, whose first element is tied
sub with_tied_element {
    my ( $first, @rest ) = @_;

    my @values = ( undef, @rest );
    tie $values[0], 'Local::RandomWalk::TiedScalar', $first;

    return \@values;
}

# A number that has been used as a string, and the other way round
sub number_and_string {
    my ($number) = @_;

    my $used = "$number";

    return $number;
}

sub string_and_number {
    my ($string) = @_;

    my $used = $string + 0;

    return $string;
}

# In UTF-8 inside Perl, though it is all ASCII
sub upgraded {
    my ($string) = @_;

    utf8::upgrade($string);

    return $string;
}

1;
