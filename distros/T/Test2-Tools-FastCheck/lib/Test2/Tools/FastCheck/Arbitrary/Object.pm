package Test2::Tools::FastCheck::Arbitrary::Object;

use v5.36;

# Ported from src/arbitrary/{record,dictionary,object,anything,json,jsonValue}.ts,
# src/arbitrary/_internals/builders/{AnyArbitrary,PartialRecordArbitrary}Builder.ts,
# src/arbitrary/_internals/helpers/{JsonConstraintsBuilder,QualifiedObjectConstraints}.ts and
# src/arbitrary/_internals/mappers/{KeyValuePairs,ValuesAndSeparateKeys}ToObject.ts

use Exporter 'import';
use JSON::PP ();
use Scalar::Util qw(refaddr);
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Arbitrary::Array qw(array sparse_array unique_array);
use Test2::Tools::FastCheck::Arbitrary::BigInt qw(big_int);
use Test2::Tools::FastCheck::Arbitrary::Constant qw(boolean constant);
use Test2::Tools::FastCheck::Arbitrary::Date qw(date);
use Test2::Tools::FastCheck::Arbitrary::Float qw(double);
use Test2::Tools::FastCheck::Arbitrary::Frequency qw(oneof option);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(max_safe_integer);
use Test2::Tools::FastCheck::Arbitrary::Recursive qw(letrec);
use Test2::Tools::FastCheck::Arbitrary::String qw(string);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Size qw(create_depth_identifier);
use Test2::Tools::FastCheck::Stringify qw(stringify);
use Test2::Tools::FastCheck::Util
    qw(assert_unmappable fail is_boolean is_number is_string ordered_pairs parse_options);

our @EXPORT_OK = qw(record dictionary object anything json json_value);

my $NO_KEY = \'no key';

sub _is_no_key ($value) { ref $value && refaddr($value) == refaddr($NO_KEY) }

sub record ($model, @args) {
    my $c     = parse_options('fc->record', ['required_keys'], \@args);
    my @pairs = ordered_pairs('fc->record', $model);
    my @keys  = map { $_->[0] } @pairs;

    is_arbitrary($_->[1]) || fail("fc->record expects an arbitrary for the key '$_->[0]'")
        for @pairs;

    my %known    = map { $_ => 1 } @keys;
    my %required = map { $_ => 1 } $c->{required_keys} ? @{ $c->{required_keys} } : @keys;

    for my $key (sort keys %required) {
        fail(
            "fc->record: required_keys cannot reference keys that have not been defined in the model: '$key'"
        ) unless $known{$key};
    }

    return tuple(map { $required{ $_->[0] } ? $_->[1] : option($_->[1], nil => $NO_KEY) } @pairs)
        ->map(
            sub ($values) {
                my %record;

                for my $index (0 .. $#keys) {
                    my $value = $values->[$index];
                    $record{ $keys[$index] } = $value unless _is_no_key($value);
                }

                return \%record;
            },
            sub ($record) {
                assert_unmappable(ref $record eq 'HASH');
                assert_unmappable(!grep { !$known{$_} } keys %$record);
                return [ map { exists $record->{$_} ? $record->{$_} : $NO_KEY } @keys ];
            },
        );
}

sub dictionary ($key_arb, $value_arb, @args) {
    my $c = parse_options('fc->dictionary', [ qw(min_keys max_keys size depth_identifier) ], \@args);

    return unique_array(
        tuple($key_arb, $value_arb),
        min_length       => $c->{min_keys},
        max_length       => $c->{max_keys},
        size             => $c->{size},
        selector         => sub ($entry) { "$entry->[0]" },
        depth_identifier => $c->{depth_identifier},
    )->map(
        sub ($entries) {
            +{ map { $_->[0] => $_->[1] } @$entries };
        },
        sub ($hash) {
            assert_unmappable(ref $hash eq 'HASH');
            return [ map { [ $_, $hash->{$_} ] } sort keys %$hash ];
        },
    );
}

my @OBJECT_CONSTRAINTS = qw(
    key values depth_size max_depth max_keys size string_unit
    with_big_int with_date with_object_string with_sparse_array
);

sub _qualified_constraints ($label, @args) {
    my $c      = parse_options($label, \@OBJECT_CONSTRAINTS, \@args);
    my $string = sub { string(size => $c->{size}, unit => $c->{string_unit}) };

    return {
        %$c,
        key    => $c->{key}    // $string->(),
        values => $c->{values} // [
            boolean(),
            max_safe_integer(),
            double(),
            $string->(),
            oneof($string->(), constant(undef), constant(undef)),
        ],
    };
}

sub _build_anything ($c) {
    my $depth_identifier = create_depth_identifier();
    my @size             = (size => $c->{size}, depth_identifier => $depth_identifier);

    my $base = oneof(
        @{ $c->{values} },
        $c->{with_big_int} ? big_int() : (),
        $c->{with_date} ? date() : (),
    );

    return letrec(sub ($tie) {
        my $as_string = sub { $tie->('anything')->map(\&stringify) };
        my $key_arb   = $c->{key};

        if ($c->{with_object_string}) {
            $key_arb = oneof(
                { weight => 10, arbitrary => $c->{key} },
                { weight => 1, arbitrary => $as_string->() },
            );
        }

        return {
            anything => oneof(
                {
                    max_depth        => $c->{max_depth},
                    depth_size       => $c->{depth_size},
                    depth_identifier => $depth_identifier
                },
                $base,
                $tie->('array'),
                $tie->('object'),
                $c->{with_object_string} ? $as_string->() : (),
                $c->{with_sparse_array}
                    ? sparse_array($tie->('anything'), max_num_elements => $c->{max_keys}, @size)
                    : (),
            ),
            keys   => $key_arb,
            array  => array($tie->('anything'), max_length => $c->{max_keys}, @size),
            object =>
                dictionary($tie->('keys'), $tie->('anything'), max_keys => $c->{max_keys}, @size),
        };
    })->{anything};
}

sub anything (@args) { _build_anything(_qualified_constraints('fc->anything', @args)) }

sub object (@args) {
    my $c = _qualified_constraints('fc->object', @args);

    return dictionary(
        $c->{key},
        _build_anything($c),
        max_keys => $c->{max_keys},
        size     => $c->{size}
    );
}

my @JSON_CONSTRAINTS = qw(depth_size max_depth string_unit);

sub json_value (@args) {
    my $c                = parse_options('fc->json_value', \@JSON_CONSTRAINTS, \@args);
    my $string           = string(unit => $c->{string_unit});
    my $depth_identifier = create_depth_identifier();
    my $base             =
        oneof(boolean(), double(no_default_infinity => 1, no_nan => 1), $string, constant(undef));

    return letrec(sub ($tie) {
        return {
            value => oneof(
                {
                    max_depth        => $c->{max_depth},
                    depth_size       => $c->{depth_size},
                    depth_identifier => $depth_identifier
                },
                $base,
                $tie->('array'),
                $tie->('object'),
            ),
            array  => array($tie->('value'), depth_identifier => $depth_identifier),
            object =>
                dictionary($string, $tie->('value'), depth_identifier => $depth_identifier),
        };
    })->{value};
}

# Not relying on a JSON module to encode: numbers have to keep all their digits
sub _to_json ($value) {
    return 'null' unless defined $value;
    return '[' . join(',', map { _to_json($_) } @$value) . ']' if ref $value eq 'ARRAY';
    return
        '{'
        . join(',', map { _json_string($_) . ':' . _to_json($value->{$_}) } sort keys %$value) . '}'
        if ref $value eq 'HASH';

    return $value ? 'true' : 'false' if is_boolean($value);
    return $value == 0 ? '0' : Test2::Tools::FastCheck::Stringify::shortest_number($value)
        if is_number($value);

    return _json_string($value);
}

sub _json_string ($s) {
    state %escapes = (
        "\n" => '\n',
        "\r" => '\r',
        "\t" => '\t',
        "\f" => '\f',
        "\b" => '\b',
        '"'  => '\"',
        '\\' => '\\\\'
    );

    $s =~ s/([\x00-\x1f"\\])/$escapes{$1} \/\/ sprintf('\\u%04x', ord $1)/ge;
    return qq{"$s"};
}

# The JSON text is made of characters, not of UTF-8 encoded bytes
sub json (@args) {
    return json_value(@args)->map(
        \&_to_json,
        sub ($text) {
            assert_unmappable(is_string($text));
            return JSON::PP->new->allow_nonref->boolean_values(!!0, !!1)->decode($text);
        },
    );
}

1;
