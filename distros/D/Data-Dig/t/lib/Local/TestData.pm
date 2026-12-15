package Local::TestData;

# Test data that shows itself, so a test's names and notes say what goes in
# and what is expected. Each object or piece of plain data is defined with
# a name, and the definition is noted as the Perl that builds it. Cases
# hold the definitions, and the format_ methods write them as Perl, with a
# definition written as its name, such as $order. build makes what a case
# defines: afresh for each case, unless a definition is shared

use strict;
use warnings;

use Carp qw(confess);
use Scalar::Util qw(blessed);
use Test::More ();

use Local::TestData::Definition;

sub new {
    my ($class) = @_;

    my $new_test_data = bless {
        definitions      => [],
        shared_instances => {},    # by definition index
    }, $class;

    return $new_test_data;
}

# Defines an object, built by calling new on its class; notes how
sub define_object {
    my ( $self, %args ) = @_;

    my $name      = delete $args{name};
    my $class     = delete $args{class};
    my $new_args  = delete $args{new};
    my $is_shared = delete $args{shared};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;
    confess 'name is required'                                if !defined $name;
    confess 'class is required'                               if !defined $class;

    if ( !defined $new_args ) {
        $new_args = [];
    }

    if ( ref $new_args ne 'HASH' && ref $new_args ne 'ARRAY' ) {
        confess 'new is a hash reference of named arguments, or an array reference of positional ones';
    }

    my $definition = $self->_define(
        name       => $name,
        class_name => $class,
        new_args   => $new_args,
        is_shared  => $is_shared,
    );

    return $definition;
}

# Defines plain data, a hash or array reference, copied for each case
# unless shared; notes it
sub define_data {
    my ( $self, %args ) = @_;

    my $name      = delete $args{name};
    my $value     = delete $args{value};
    my $is_shared = delete $args{shared};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;
    confess 'name is required'                                if !defined $name;

    if ( ref $value ne 'HASH' && ref $value ne 'ARRAY' ) {
        confess 'value is a hash or array reference; write a plain scalar in the case itself';
    }

    my $definition = $self->_define(
        name      => $name,
        value     => $value,
        is_shared => $is_shared,
    );

    return $definition;
}

sub _define {
    my ( $self, %fields ) = @_;

    my $definition = Local::TestData::Definition->new( %fields, index => scalar @{ $self->{definitions} } );
    push @{ $self->{definitions} }, $definition;

    my $built_by
        = defined $definition->class_name
        ? $definition->class_name . '->new' . $self->_format_new_args( $definition->new_args )
        : $self->format_value( $definition->value );
    my $shared_note = $definition->is_shared ? ', one instance shared by every case' : '';

    Test::More::note( 'fixture $' . $definition->name . " = $built_by$shared_note" );

    return $definition;
}

sub _format_new_args {
    my ( $self, $new_args ) = @_;

    my @formatted_args
        = ref $new_args eq 'HASH'
        ? map { _format_hash_key($_) . ' => ' . $self->format_value( $new_args->{$_} ) } sort keys %$new_args
        : map { $self->format_value($_) } @$new_args;
    my $formatted_new_args = @formatted_args ? '(' . join( ', ', @formatted_args ) . ')' : '';

    return $formatted_new_args;
}

# A copy of the value with each definition in it built: afresh, or the one
# instance of a shared definition
sub build {
    my ( $self, $value ) = @_;

    my %instance_of = $self->_build_definitions_in($value);
    my $built       = _copy_with_instances( $value, \%instance_of );

    return $built;
}

# Builds each definition the value holds, and each those hold in turn, in
# the order defined, so one is built before any that uses it
sub _build_definitions_in {
    my ( $self, $value ) = @_;

    my %definition_at;
    my @to_search = ($value);

    while (@to_search) {
        my $searched = shift @to_search;

        if ( _is_definition($searched) ) {
            my $index = $searched->index;
            next if $definition_at{$index};

            $definition_at{$index} = $searched;

            if ( !$self->{shared_instances}{$index} ) {
                push @to_search, defined $searched->class_name ? $searched->new_args : $searched->value;
            }

        } elsif ( ref $searched eq 'ARRAY' ) {
            push @to_search, @$searched;

        } elsif ( ref $searched eq 'HASH' ) {
            push @to_search, values %$searched;
        }
    }

    my %instance_of;

    for my $index ( sort { $a <=> $b } keys %definition_at ) {
        my $definition = $definition_at{$index};

        if ( my $shared_instance = $self->{shared_instances}{$index} ) {
            $instance_of{$index} = $shared_instance;
            next;
        }

        my $instance;

        if ( defined $definition->class_name ) {
            my $new_args = _copy_with_instances( $definition->new_args, \%instance_of );
            $instance = $definition->class_name->new( ref $new_args eq 'HASH' ? %$new_args : @$new_args );

        } else {
            $instance = _copy_with_instances( $definition->value, \%instance_of );
        }

        if ( $definition->is_shared ) {
            $self->{shared_instances}{$index} = $instance;
        }

        $instance_of{$index} = $instance;
    }

    return %instance_of;
}

# Copies plain hashes and arrays, and puts each definition's instance in
# its place; anything else is kept as it is
sub _copy_with_instances {
    my ( $value, $instance_of ) = @_;

    my $copy;
    my @to_copy = ( { from => $value, to => \$copy } );

    while ( my $next = shift @to_copy ) {
        my $from = $next->{from};
        my $to   = $next->{to};

        if ( _is_definition($from) ) {
            ${$to} = $instance_of->{ $from->index };

        } elsif ( ref $from eq 'ARRAY' ) {
            my @array_copy;
            ${$to} = \@array_copy;
            push @to_copy, map { { from => $from->[$_], to => \$array_copy[$_] } } 0 .. $#$from;

        } elsif ( ref $from eq 'HASH' ) {
            my %hash_copy;
            ${$to} = \%hash_copy;
            push @to_copy, map { { from => $from->{$_}, to => \$hash_copy{$_} } } keys %$from;

        } else {
            ${$to} = $from;
        }
    }

    return $copy;
}

# A call as Perl, such as dig($order, 'customer', 'city')
sub format_call {
    my ( $self, $function_name, @args ) = @_;

    my $formatted_call = "$function_name(" . join( ', ', map { $self->format_value($_) } @args ) . ')';

    return $formatted_call;
}

# A list as Perl, such as () or ('a', 'b'); one value needs no parentheses
# to be a list in Perl, so it is written as itself, such as 'Oakland'
sub format_list {
    my ( $self, @list ) = @_;

    my $formatted_list
        = @list == 1
        ? $self->format_value( $list[0] )
        : '(' . join( ', ', map { $self->format_value($_) } @list ) . ')';

    return $formatted_list;
}

# The parts of a reference's Perl: text, and values to format in turn
my %PARTS_OF_REFERENCE = (
    ARRAY => sub {
        my ($array) = @_;

        my @elements = map { ( { text => ', ' }, { value => $_ } ) } @$array;
        shift @elements;

        my @array_parts = @elements ? ( { text => '[ ' }, @elements, { text => ' ]' } ) : { text => '[]' };

        return @array_parts;
    },
    HASH => sub {
        my ($hash) = @_;

        my @pairs = map { ( { text => ', ' }, { text => _format_hash_key($_) . ' => ' }, { value => $hash->{$_} } ) }
            sort keys %$hash;
        shift @pairs;

        my @hash_parts = @pairs ? ( { text => '{ ' }, @pairs, { text => ' }' } ) : { text => '{}' };

        return @hash_parts;
    },
    CODE   => sub { return { text => 'sub {...}' } },
    SCALAR => sub { return ( { text => '\\' }, { value => ${ $_[0] } } ) },
    REF    => sub { return ( { text => '\\' }, { value => ${ $_[0] } } ) },
);

# A value as Perl, laid out as perltidy would, with a definition written as
# its name
sub format_value {
    my ( $self, $value ) = @_;

    my $formatted_value = '';
    my @to_format       = ( { value => $value } );

    while ( my $next = shift @to_format ) {
        if ( exists $next->{text} ) {
            $formatted_value .= $next->{text};
            next;
        }

        my $formatted = $next->{value};
        my @parts;

        if ( defined( my $defined_name = _defined_name($formatted) ) ) {
            @parts = { text => "\$$defined_name" };

        } elsif ( !ref $formatted ) {
            @parts = { text => _format_scalar($formatted) };

        } elsif ( my $parts_of_reference = $PARTS_OF_REFERENCE{ ref $formatted } ) {
            @parts = $parts_of_reference->($formatted);

        } else {
            confess 'An object not built from a definition, or a reference with no Perl to write: ' . ref $formatted;
        }

        unshift @to_format, @parts;
    }

    return $formatted_value;
}

# The name a definition was given; undef for any other value
sub _defined_name {
    my ($value) = @_;

    my $defined_name = _is_definition($value) ? $value->name : undef;

    return $defined_name;
}

sub _format_hash_key {
    my ($key) = @_;

    my $formatted_key = $key =~ /\A (?: [A-Za-z_]\w* | -? (?: 0 | [1-9]\d* ) ) \z/x ? $key : _format_scalar($key);

    return $formatted_key;
}

# undef, an integer bare, such as 5, or any other string quoted, such as '1.5'
sub _format_scalar {
    my ($scalar) = @_;

    my $formatted_scalar;

    if ( !defined $scalar ) {
        $formatted_scalar = 'undef';

    } elsif ( $scalar =~ /\A -? (?: 0 | [1-9]\d* ) \z/x ) {
        $formatted_scalar = $scalar;

    } elsif ( $scalar =~ /[^\x20-\x7e]/ ) {
        my %escape_for = ( "\n" => '\n', "\t" => '\t' );
        ( my $escaped = $scalar ) =~ s{ ( [\\"\$\@] ) }{\\$1}xg;
        $escaped =~ s{ ( [^\x20-\x7e] ) }{ $escape_for{$1} || sprintf '\x{%x}', ord $1 }xge;
        $formatted_scalar = qq{"$escaped"};

    } else {
        ( my $escaped = $scalar ) =~ s{ ( [\\'] ) }{\\$1}xg;
        $formatted_scalar = qq{'$escaped'};
    }

    return $formatted_scalar;
}

sub _is_definition {
    my ($value) = @_;

    my $is_definition = blessed $value && $value->isa('Local::TestData::Definition');

    return $is_definition;
}

1;
