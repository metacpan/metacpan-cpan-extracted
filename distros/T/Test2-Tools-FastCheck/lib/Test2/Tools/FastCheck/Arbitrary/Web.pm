package Test2::Tools::FastCheck::Arbitrary::Web;

use v5.36;

# Ported from src/arbitrary/{domain,emailAddress,ipV4,ipV4Extended,ipV6}.ts,
# src/arbitrary/web{Authority,Fragments,Path,QueryParameters,Segment,Url}.ts,
# src/arbitrary/_internals/builders/{CharacterRange,StringifiedNat,UriPath,UriQueryOrFragment}ArbitraryBuilder.ts and
# src/arbitrary/_internals/mappers/{EntitiesToIPv6,NatToStringifiedNat,PartsToUrl,SegmentsToPath}.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Arbitrary::Array qw(array);
use Test2::Tools::FastCheck::Arbitrary::Constant qw(constant constant_from map_to_constant);
use Test2::Tools::FastCheck::Arbitrary::Frequency qw(oneof option);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer nat);
use Test2::Tools::FastCheck::Arbitrary::String qw(string);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(adapter);
use Test2::Tools::FastCheck::Size qw(relative_size_to_size resolve_size);
use Test2::Tools::FastCheck::Util qw(assert_unmappable is_string parse_options);

our @EXPORT_OK = qw(
    domain email_address ip_v4 ip_v4_extended ip_v6
    web_authority web_fragments web_path web_query_parameters web_segment web_url
);

my $LOWER   = { num => 26, build => sub ($v) { chr($v + 97) } };
my $UPPER   = { num => 26, build => sub ($v) { chr($v + 65) } };
my $NUMERIC = { num => 10, build => sub ($v) { chr($v + 48) } };

sub _others ($others) {
    return { num => length $others, build => sub ($v) { substr $others, $v, 1 } };
}

sub _percent_encode ($c) {
    my $encoded = $c;
    utf8::encode($encoded);
    $encoded =~ s/([^A-Za-z0-9\-_.!~*'()])/sprintf '%%%02X', ord $1/ge;
    return $c ne $encoded ? $encoded : sprintf '%%%x', ord $c;
}

sub _percent_decode ($value) {
    assert_unmappable(is_string($value) && $value =~ /\A(?:%[0-9A-Fa-f]{2})+\z/);
    my $decoded = $value =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ger;
    assert_unmappable(utf8::decode($decoded)
        && length $decoded == 1
        && _percent_encode($decoded) eq $value);

    return $decoded;
}

sub _lower_alpha () { state $arb = map_to_constant($LOWER) }

sub _lower_alpha_numeric ($others) {
    state %cache;
    return $cache{$others} //= map_to_constant($LOWER, $NUMERIC, _others($others));
}

sub _alpha_numeric_percent ($others) {
    state %cache;
    return $cache{$others} //= oneof(
        {
            weight    => 10,
            arbitrary => map_to_constant($LOWER, $UPPER, $NUMERIC, _others($others))
        },
        {
            weight    => 1,
            arbitrary => string(unit => 'binary', min_length => 1, max_length => 1)
                ->map(\&_percent_encode, \&_percent_decode),
        },
    );
}

# Splitting on a separator, keeping the empty trailing fields
sub _split ($separator, $value) {
    assert_unmappable(is_string($value));
    return length $value ? split(/\Q$separator\E/, $value, -1) : ('');
}

sub _subdomain_label ($size) {
    my $alpha_numeric = _lower_alpha_numeric('');
    my $middle        = string(unit => _lower_alpha_numeric('-'), size => $size, max_length => 61);

    return tuple($alpha_numeric, option(tuple($middle, $alpha_numeric)))->map(
        sub ($parts) {
            defined $parts->[1] ? $parts->[0] . $parts->[1][0] . $parts->[1][1] : $parts->[0];
        },
        sub ($value) {
            assert_unmappable(is_string($value) && length $value);
            return [ $value, undef ] if length $value == 1;
            return [ substr($value, 0, 1), [ substr($value, 1, -1), substr($value, -1) ] ];
        },
    )
        ->filter(sub ($label) { length $label <= 63 && $label !~ /\Axn--/ });
}

sub domain (@args) {
    my $c              = parse_options('fc->domain', ['size'], \@args);
    my $size           = resolve_size($c->{size});
    my $size_minus_one = relative_size_to_size('-1', $size);
    my $suffix         =
        string(unit => _lower_alpha(), min_length => 2, max_length => 63, size => $size_minus_one);
    my $labels =
        array(_subdomain_label($size), size => $size_minus_one, min_length => 1, max_length => 127);

    # The full name must not exceed 255 characters
    my $adapt = sub ($data) {
        my ($sub_domains, $suffix_value) = @$data;
        my $length = length $suffix_value;

        for my $index (0 .. $#$sub_domains) {
            $length += 1 + length $sub_domains->[$index];
            return [ [ [ @$sub_domains[ 0 .. $index - 1 ] ], $suffix_value ] ] if $length > 255;
        }

        return undef;
    };

    return adapter(tuple($labels, $suffix), $adapt)->map(
        sub ($data) { join('.', @{ $data->[0] }) . ".$data->[1]" },
        sub ($value) {
            my @parts  = _split('.', $value);
            my $suffix = pop @parts;
            return [ \@parts, $suffix ];
        },
    );
}

sub email_address (@args) {
    my $c    = parse_options('fc->email_address', ['size'], \@args);
    my @size = (size => $c->{size});

    my $part = string(
        unit       => _lower_alpha_numeric(q{!#$%&'*+-/=?^_`{|}~}),
        min_length => 1,
        max_length => 64,
        @size
    );

    # The local part must not exceed 64 characters
    my $adapt = sub ($parts) {
        my $length = length $parts->[0];

        for my $index (1 .. $#$parts) {
            $length += 1 + length $parts->[$index];
            return [ [ @$parts[ 0 .. $index - 1 ] ] ] if $length > 64;
        }

        return undef;
    };

    my $local_part = adapter(array($part, min_length => 1, max_length => 32, @size), $adapt)
        ->map(sub ($parts) { join '.', @$parts }, sub ($value) { [ _split('.', $value) ] });

    return tuple($local_part, domain(@size))
        ->map(
            sub ($data) { "$data->[0]\@$data->[1]" },
            sub ($value) { [ (_split('@', $value))[ 0, 1 ] ] }
        );
}

sub _try_parse_nat ($string, $format) {
    my $valid =
        $format eq '%x' ? $string =~ /\A[0-9a-f]+\z/
        : $format eq '%o' ? $string =~ /\A[0-7]+\z/
        : $string =~ /\A[0-9]+\z/;

    assert_unmappable($valid && length $string <= 15);
    no warnings 'portable';
    my $n = $format eq '%x' ? hex $string : $format eq '%o' ? oct "0$string" : $string + 0;
    assert_unmappable(sprintf($format, $n) eq $string);

    return $n;
}

sub ip_v4 () {
    return tuple((nat(255)) x 4)->map(
        sub ($data) { join '.', @$data },
        sub ($value) { [ map { _try_parse_nat($_, '%d') } _split('.', $value) ] },
    );
}

# Decimal, octal and hexadecimal representations
sub _stringified_nat ($max) {
    return tuple(constant_from('dec', 'oct', 'hex'), nat($max))->map(
        sub ($options) {
            my ($style, $v) = @$options;
            return
                $style eq 'oct' ? sprintf('0%o', $v)
                : $style eq 'hex' ? sprintf('0x%x', $v)
                : "$v";
        },
        sub ($value) {
            assert_unmappable(is_string($value));
            return [ 'hex', _try_parse_nat(substr($value, 2), '%x') ] if $value =~ /\A0x/;
            return [ 'oct', _try_parse_nat(substr($value, 1), '%o') ] if $value =~ /\A0./s;
            return [ 'dec', _try_parse_nat($value, '%d') ];
        },
    );
}

sub ip_v4_extended () {
    my @mappers = (sub ($data) { join '.', @$data }, sub ($value) { [ _split('.', $value) ] });
    my $byte    = _stringified_nat(255);

    return oneof(
        tuple($byte, $byte, $byte, $byte)->map(@mappers),
        tuple($byte, $byte, _stringified_nat(65535))->map(@mappers),
        tuple($byte, _stringified_nat(0xffffff))->map(@mappers),
        _stringified_nat(0xffffffff),
    );
}

# Splits "a:b:c:d" into its leading groups and its last 32 bits: "c:d" or an IPv4
sub _extract_groups_and_last ($value) {
    my @groups = _split(':', $value);

    if (@groups >= 2 && length $groups[-1] <= 4) {
        my @last = splice @groups, -2;
        return (\@groups, join ':', @last);
    }

    my $last = pop @groups;
    return (\@groups, $last);
}

sub ip_v6 () {
    state $hexa = integer(min => 0, max => 15)->map(
        sub ($n) { sprintf '%x', $n },
        sub ($c) {
            assert_unmappable(is_string($c) && $c =~ /\A[0-9a-f]\z/);
            hex $c;
        },
    );

    my $h16 = string(unit => $hexa, min_length => 1, max_length => 4, size => 'max');

    my $ls32 = oneof(
        tuple($h16, $h16)->map(
            sub ($data) { join ':', @$data },
            sub ($value) {
                assert_unmappable(is_string($value) && $value =~ /:/);
                [ (_split(':', $value))[ 0, 1 ] ];
            },
        ),
        ip_v4(),
    );

    my $groups =
        sub ($min, $max) { array($h16, min_length => $min, max_length => $max, size => 'max') };

    my $halves = sub ($value) {
        assert_unmappable(is_string($value) && $value =~ /\A(.*?)::(.*)\z/s);
        my ($begin, $end) = ($1, $2);
        return ([ length $begin ? _split(':', $begin) : () ], $end);
    };

    my @multi_trailing = (
        sub ($data) {
            join(':', @{ $data->[0] }) . '::' . join(':', @{ $data->[1] }) . ":$data->[2]";
        },
        sub ($value) {
            my ($begin, $end) = $halves->($value);
            return [ $begin, _extract_groups_and_last($end) ];
        },
    );

    my @single_trailing = (
        sub ($data) { join(':', @{ $data->[0] }) . "::$data->[1]" },
        sub ($value) { [ $halves->($value) ] },
    );

    return oneof(
        tuple($groups->(6, 6), $ls32)->map(
            sub ($data) { join(':', @{ $data->[0] }) . ":$data->[1]" },
            sub ($value) { [ _extract_groups_and_last($value) ] },
        ),
        tuple($groups->(5, 5), $ls32)->map(
            sub ($data) { '::' . join(':', @{ $data->[0] }) . ":$data->[1]" },
            sub ($value) {
                assert_unmappable(is_string($value) && $value =~ /\A::/);
                return [ _extract_groups_and_last(substr $value, 2) ];
            },
        ),
        tuple($groups->(0, 1), $groups->(4, 4), $ls32)->map(@multi_trailing),
        tuple($groups->(0, 2), $groups->(3, 3), $ls32)->map(@multi_trailing),
        tuple($groups->(0, 3), $groups->(2, 2), $ls32)->map(@multi_trailing),
        tuple($groups->(0, 4), $h16, $ls32)->map(
            sub ($data) { $multi_trailing[0]->([ $data->[0], [ $data->[1] ], $data->[2] ]) },
            sub ($value) {
                my ($begin, $middle, $last) = @{ $multi_trailing[1]->($value) };
                return [ $begin, join(':', @$middle), $last ];
            },
        ),
        tuple($groups->(0, 5), $ls32)->map(@single_trailing),
        tuple($groups->(0, 6), $h16)->map(@single_trailing),
        tuple($groups->(0, 7))->map(
            sub ($data) { join(':', @{ $data->[0] }) . '::' },
            sub ($value) {
                assert_unmappable(is_string($value) && $value =~ /::\z/);
                my $begin = substr $value, 0, -2;
                return [ [ length $begin ? _split(':', $begin) : () ] ];
            },
        ),
    );
}

sub web_authority (@args) {
    my $c = parse_options(
        'fc->web_authority',
        [ qw(size with_user_info with_port with_ip_v4 with_ip_v6 with_ip_v4_extended) ],
        \@args
    );

    my @size = (size => $c->{size});

    my @hostnames = (
        domain(@size),
        $c->{with_ip_v4} ? ip_v4() : (),
        $c->{with_ip_v6}
            ? ip_v6()->map(
                sub ($s) { "[$s]" },
                sub ($value) {
                    assert_unmappable(is_string($value) && $value =~ /\A\[(.*)\]\z/s);
                    $1;
                },
            )
            : (),
        $c->{with_ip_v4_extended} ? ip_v4_extended() : (),
    );

    my $user_info =
        $c->{with_user_info}
        ? option(string(unit => _alpha_numeric_percent(q{-._~!$&'()*+,;=:}), @size))
        : constant(undef);

    return tuple(
        $user_info,
        oneof(@hostnames),
        $c->{with_port} ? option(nat(65535)) : constant(undef)
    )->map(
        sub ($data) {
            my ($user, $host, $port) = @$data;
            return (defined $user ? "$user\@" : '') . $host . (defined $port ? ":$port" : '');
        },
        sub ($value) {
            assert_unmappable(is_string($value));
            my $user = $value =~ s/\A([^@]*)\@// ? $1 : undef;
            my $port = $value =~ s/:([0-9]+)\z// ? $1 + 0 : undef;
            return [ $user, $value, $port ];
        },
    );
}

sub _query_or_fragment ($size) {
    string(unit => _alpha_numeric_percent(q{-._~!$&'()*+,;=:@/?}), size => $size);
}

sub web_fragments (@args) {
    _query_or_fragment(parse_options('fc->web_fragments', ['size'], \@args)->{size});
}

sub web_query_parameters (@args) {
    _query_or_fragment(parse_options('fc->web_query_parameters', ['size'], \@args)->{size});
}

sub web_segment (@args) {
    my $c = parse_options('fc->web_segment', ['size'], \@args);
    return string(unit => _alpha_numeric_percent(q{-._~!$&'()*+,;=:@}), size => $c->{size});
}

my %SQRT_SIZE = (
    xsmall => [ 'xsmall', 'xsmall' ],
    small  => [ 'small', 'xsmall' ],
    medium => [ 'small', 'small' ],
    large  => [ 'medium', 'small' ],
    xlarge => [ 'medium', 'medium' ],
);

sub web_path (@args) {
    my $c     = parse_options('fc->web_path', ['size'], \@args);
    my @sizes = @{ $SQRT_SIZE{ resolve_size($c->{size}) } };

    my $build = sub ($segment_size, $num_segment_size) {
        return array(web_segment(size => $segment_size), size => $num_segment_size)->map(
            sub ($segments) {
                join '', map { "/$_" } @$segments;
            },
            sub ($value) {
                assert_unmappable(is_string($value) && $value =~ m{\A(?:/|\z)});
                my (undef, @segments) = _split('/', $value);
                return \@segments;
            },
        );
    };

    return $build->(@sizes) if $sizes[0] eq $sizes[1];

    return oneof($build->(@sizes), $build->(reverse @sizes));
}

sub web_url (@args) {
    my $c = parse_options(
        'fc->web_url',
        [ qw(size valid_schemes authority_settings with_query_parameters with_fragments) ],
        \@args
    );

    my $size      = resolve_size($c->{size});
    my %authority = %{ $c->{authority_settings} // {} };

    $authority{size} =
        defined $authority{size} ? relative_size_to_size($authority{size}, $size) : $size;

    return tuple(
        constant_from(@{ $c->{valid_schemes} // [ 'http', 'https' ] }),
        web_authority(\%authority),
        web_path(size => $size),
        $c->{with_query_parameters}
            ? option(web_query_parameters(size => $size))
            : constant(undef),
        $c->{with_fragments} ? option(web_fragments(size => $size)) : constant(undef),
    )->map(
        sub ($data) {
            my ($scheme, $authority, $path, $query, $fragments) = @$data;
            return
                "$scheme://$authority$path"
                . (defined $query ? "?$query" : '')
                . (defined $fragments ? "#$fragments" : '');
        },
        sub ($value) {
            state $allowed = qr{[A-Za-z0-9\-._~!\$&'()*+,;=:\@/?%]*};
            assert_unmappable(is_string($value)
                && $value =~
                m{\A([A-Za-z][A-Za-z0-9+.-]*)://([^/?#]*)([^?#]*)(?:\?($allowed))?(?:#($allowed))?\z}
            );

            return [ $1, $2, $3, $4, $5 ];
        },
    );
}

1;
