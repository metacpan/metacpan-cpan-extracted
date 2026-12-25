use v5.36;
use lib 't/lib';
use Test2::V0;

# Whatever the constraints and the seed: the generated and the shrunk values are
# correct, and the same seed leads to the same value.

use ArbitraryAssertions;
use List::Util qw(all max min uniq);
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Util
    qw(INFINITY is_big_int is_boolean is_integer is_neg_zero is_number is_string);

sub correct ($name, @args) {
    ok lives { assert_arbitrary(@args) }, $name or diag $@;
}

sub range ($arb, $min = 'min', $max = 'max') {
    return fc->tuple($arb, $arb)->map(sub ($t) {
        my ($x, $y) = sort { $a <=> $b } @$t;
        +{ $min => $x, $max => $y };
    });
}

# Excluding both bounds is an error when they are consecutive numbers. Stay away from that.
sub has_values_in_between ($min, $max) {
    return $min != $max && min(abs $min, abs $max) < 1e30 if max(abs $min, abs $max) == INFINITY;
    return $max - $min > max(1e-40, 1e-6 * max(abs $min, abs $max));
}

# -0 is considered as strictly lower than 0
sub is_before ($x, $y) { $x < $y || $x == $y && is_neg_zero($x) && !is_neg_zero($y) }

my $lengths = range(fc->nat(6), 'min_length', 'max_length');

sub has_length ($n, $c) { $c->{min_length} <= $n && $n <= $c->{max_length} }

subtest numbers => sub {
    correct
            integer => sub ($c) { fc->integer($c) },
            sub ($v, $c) { is_integer($v) && $c->{min} <= $v && $v <= $c->{max} },
            constraints     => range(fc->max_safe_integer),
            without_context => 1;

    correct
            nat => sub ($c) { fc->nat($c) },
            sub ($v, $c) { is_integer($v) && 0 <= $v && $v <= $c },
            constraints     => fc->nat,
            without_context => 1;

    correct
            big_int => sub ($c) { fc->big_int($c) },
            sub ($v, $c) { is_big_int($v) && $c->{min} <= $v && $v <= $c->{max} },
            constraints     => range(fc->big_int),
            without_context => 1;

    for my $type (qw(double float)) {
        my $is_float =
                sub ($v) { $type eq 'double' || $v != $v || unpack('f', pack 'f', $v) == $v };

        correct
                $type => sub ($c) { fc->$type($c) },
                sub ($v, $c) {
            is_number($v)
                    && $is_float->($v)
                    && (
                        $v != $v
                            ? !$c->{no_nan}
                            : ($c->{min_excluded} ? is_before($c->{min}, $v) : $c->{min} <= $v)
                            && ($c->{max_excluded} ? is_before($v, $c->{max}) : $v <= $c->{max})
                    );
        },
                constraints => fc->tuple(
                    range(fc->$type(no_nan => 1)),
                    fc->record({ map { $_ => fc->boolean } qw(min_excluded max_excluded no_nan) }),
                )->filter(sub ($t) { has_values_in_between($t->[0]{min}, $t->[0]{max}) })
                ->map(sub ($t) { +{ %{ $t->[0] }, %{ $t->[1] } } }),
                without_context => 1;

        correct "$type without integers" =>
                sub ($c) { fc->$type(no_integer => 1, no_default_infinity => $c) },
                sub ($v, $c) {
            is_number($v) && $is_float->($v) && !is_integer($v) && (!$c || abs($v) != INFINITY);
        },
                constraints     => fc->boolean,
                without_context => 1;
    }

    correct
            boolean                                          => sub ($c) { fc->boolean },
            sub ($v, $c) { is_boolean($v) }, without_context => 1;

    correct falsy => sub ($c) { fc->falsy }, sub ($v, $c) { !$v }, without_context => 1;

    correct
            date => sub ($c) { fc->date($c) },
            sub ($v, $c) { $v->isa('Time::Piece') && $c->{min} <= $v->epoch && $v->epoch <= $c->{max} },
            constraints     => range(fc->integer),
            without_context => 1;
};

subtest strings => sub {
    my %units = (
        'grapheme-ascii'     => qr/[\x20-\x7e]/,
        'binary-ascii'       => qr/[\x00-\x7f]/,
        'binary'             => qr/[^\x{d800}-\x{dfff}]/,
        'grapheme-composite' => qr/[^\p{M}\p{Cc}\p{Cs}]/,
        'grapheme'           => qr/\X/,
    );

    for my $unit (sort keys %units) {
        correct
                "string of $unit" => sub ($c) { fc->string(%$c, unit => $unit) },
                sub ($v, $c) {
            is_string($v)
                    && $v =~ /\A(?:$units{$unit}){$c->{min_length},}\z/s
                    && ($unit eq 'grapheme' || length $v <= $c->{max_length});
        },
                constraints     => $lengths,
                without_context => 1;
    }

    correct
            base64_string => sub ($c) { fc->base64_string(min_length => $c->{min_length}) },
            sub ($v, $c) {
        length($v) % 4 == 0
                && length($v) >= $c->{min_length}
                && $v =~ m{\A[A-Za-z0-9+/]*={0,2}\z};
    },
            constraints     => $lengths,
            without_context => 1;

    correct
            lorem => sub ($c) { fc->lorem(max_count => $c) },
            sub ($v, $c) {
        my @w = split / /, $v;
        @w >= 1 && @w <= $c && $v !~ /,/;
    },
            constraints     => fc->integer(min => 1, max => 9),
            without_context => 1;

    correct
            'lorem sentences' => sub ($c) { fc->lorem(max_count => $c, mode => 'sentences') },
            sub ($v, $c) {
        my @s = split /(?<=\.) /, $v;
        @s >= 1 && @s <= $c && all { /\A[A-Z][a-z, ]*(?<!,)\.\z/ } @s;
    },
            constraints     => fc->integer(min => 1, max => 4),
            without_context => 1;

    correct
            mixed_case => sub ($c) { fc->mixed_case(fc->constant($c)) },
            sub ($v, $c) { lc $v eq lc $c },
            constraints => fc->string;

    correct 'mixed_case with untoggle_all' => sub ($c) {
        fc->mixed_case(fc->constant(lc $c), untoggle_all => sub ($s) { lc $s });
    },
            sub ($v, $c) { lc $v eq lc $c },
            constraints     => fc->string(size => 'medium'),
            without_context => 1;

    correct
            uuid => sub ($c) { fc->uuid(version => $c) },
            sub ($v, $c) {
        $v =~ /\A[0-9a-f]{8}-[0-9a-f]{4}-([0-9a-f])[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/
                && grep { hex $1 == $_ } @$c;
    },
            constraints     => fc->subarray([ 1 .. 15 ], min_length => 1),
            without_context => 1;

    correct
            ulid => sub ($c) { fc->ulid },
            sub ($v, $c) { $v =~ /\A[0-7][0-9A-HJKMNP-TV-Z]{25}\z/ }, without_context => 1;
};

subtest web => sub {
    my $sizes  = fc->constant_from(undef, 'xsmall', 'medium');
    my $byte   = qr/(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/;
    my $ip_v4  = qr/$byte(?:\.$byte){3}/;
    my $label  = qr/(?!xn--)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/;
    my $domain = qr/(?=.{1,255}\z)$label(?:\.$label)*\.[a-z]{2,63}/;
    my $chars  = qr/(?:[A-Za-z0-9\-._~!\$&'()*+,;=:\@]|%[0-9a-fA-F]{2})*/;

    my $is_ip_v6 = sub ($v) {
        my $groups = $v =~ s/$ip_v4\z/0:0/r;
        return !!0 unless $groups =~ /\A[0-9a-f:]+\z/ && $groups !~ /[0-9a-f]{5}|:::|::.*::/;
        my @groups = grep { length } split /:/, $groups;
        return $groups =~ /::/ ? @groups <= 7 : @groups == 8 && $groups !~ /\A:|:\z/;
    };

    correct
            ip_v4                                                => sub ($c) { fc->ip_v4 },
            sub ($v, $c) { $v =~ /\A$ip_v4\z/ }, without_context => 1;

    correct
            ip_v4_extended => sub ($c) { fc->ip_v4_extended },
            sub ($v, $c) {
        $v =~
                /\A(?:0x[0-9a-f]+|0[0-7]*|[1-9][0-9]*)(?:\.(?:0x[0-9a-f]+|0[0-7]*|[1-9][0-9]*)){0,3}\z/;
    }, without_context => 1;

    correct
            ip_v6                                             => sub ($c) { fc->ip_v6 },
            sub ($v, $c) { $is_ip_v6->($v) }, without_context => 1;

    correct
            domain => sub ($c) { fc->domain(size => $c) },
            sub ($v, $c) { $v =~ /\A$domain\z/ },
            constraints     => $sizes,
            without_context => 1;

    correct
            email_address => sub ($c) { fc->email_address(size => $c) },
            sub ($v, $c) {
        $v =~
                m{\A(?=[^\@]{1,64}\@)[a-z0-9!#\$%&'*+\-/=?^_`{|}~]+(?:\.[a-z0-9!#\$%&'*+\-/=?^_`{|}~]+)*\@(.*)\z}
                && $1 =~ /\A$domain\z/;
    },
            constraints     => $sizes,
            without_context => 1;

    correct
            web_segment => sub ($c) { fc->web_segment(size => $c) },
            sub ($v, $c) { $v =~ /\A$chars\z/ },
            constraints     => $sizes,
            without_context => 1;

    correct
            web_path => sub ($c) { fc->web_path(size => $c) },
            sub ($v, $c) { $v =~ m{\A(?:/$chars)*\z} },
            constraints     => $sizes,
            without_context => 1;

    correct
            web_query_parameters                                            => sub ($c) { fc->web_query_parameters },
            sub ($v, $c) { $v =~ m{\A(?:$chars|[/?])*\z} }, without_context => 1;

    correct
            web_fragments                                                   => sub ($c) { fc->web_fragments },
            sub ($v, $c) { $v =~ m{\A(?:$chars|[/?])*\z} }, without_context => 1;

    correct
            web_authority => sub ($c) { fc->web_authority($c) },
            sub ($v, $c) {
        return !!0 if $v =~ s/\A($chars)\@// && !$c->{with_user_info};
        return !!0 if $v =~ s/:([0-9]+)\z// && (!$c->{with_port} || $1 > 65535);
        return
                $v =~ /\A$domain\z/
                || $c->{with_ip_v4} && $v =~ /\A$ip_v4\z/
                || $c->{with_ip_v6} && $v =~ /\A\[(.*)\]\z/ && $is_ip_v6->($1);
    },
            constraints =>
            fc->record(
                { map { $_ => fc->boolean } qw(with_user_info with_port with_ip_v4 with_ip_v6) }
            );

    correct
            web_url => sub ($c) { fc->web_url($c) },
            sub ($v, $c) {
        $v =~ m{\Ahttps?://[^/?#]+(?:/$chars)*(\?[^#]*)?(\#.*)?\z}
                && (!defined $1 || $c->{with_query_parameters})
                && (!defined $2 || $c->{with_fragments});
    },
            constraints =>
            fc->record({ map { $_ => fc->boolean } qw(with_query_parameters with_fragments) }),
            without_context => 1;
};

subtest collections => sub {
    correct
            array => sub ($c) { fc->array(fc->nat(9), $c) },
            sub ($v, $c) {
        has_length(scalar @$v, $c) && all { $_ <= 9 } @$v;
    },
            constraints     => $lengths,
            without_context => 1;

    correct
            unique_array => sub ($c) { fc->unique_array(fc->nat(9), $c) },
            sub ($v, $c) { has_length(scalar @$v, $c) && @$v == uniq @$v },
            constraints     => $lengths,
            without_context => 1;

    correct sparse_array => sub ($c) {
        fc->sparse_array(
            fc->nat(9),
            min_num_elements => $c->{min_length},
            max_num_elements => $c->{max_length},
            no_trailing_hole => 1
        );
    },
            sub ($v, $c) {
        has_length(scalar(grep { exists $v->[$_] } 0 .. $#$v), $c) && (!@$v || exists $v->[-1]);
    },
            constraints     => $lengths,
            without_context => 1;

    correct
            subarray => sub ($c) { fc->subarray([ 1 .. 6 ], $c) },
            sub ($v, $c) {
        has_length(scalar @$v, $c) && all { $v->[ $_ - 1 ] < $v->[$_] } 1 .. $#$v;
    },
            constraints     => $lengths,
            without_context => 1;

    correct
            shuffled_subarray => sub ($c) { fc->shuffled_subarray([ 1 .. 6 ], $c) },
            sub ($v, $c) {
        has_length(scalar @$v, $c) && @$v == uniq(@$v) && all { 1 <= $_ && $_ <= 6 } @$v;
    },
            constraints     => $lengths,
            without_context => 1;

    correct
            tuple => sub ($c) { fc->tuple(fc->nat, fc->string) },
            sub ($v, $c) { @$v == 2 && is_integer($v->[0]) && is_string($v->[1]) },
            without_context => 1;

    correct
            clone => sub ($c) { fc->clone(fc->array(fc->nat), $c) },
            sub ($v, $c) {
        @$v == $c && all { "@{ $v->[0] }" eq "@$_" } @$v;
    }, constraints => fc->nat(4);

    correct record => sub ($c) {
        fc->record({ x => fc->nat, y => fc->string, z => fc->boolean }, required_keys => $c);
    },
            sub ($v, $c) {
        (all { exists $v->{$_} } @$c) && all { /\A[xyz]\z/ } keys %$v;
    },
            constraints     => fc->subarray([ qw(x y z) ]),
            without_context => 1;

    correct dictionary => sub ($c) {
        fc->dictionary(
            fc->string,
            fc->nat,
            min_keys => $c->{min_length},
            max_keys => $c->{max_length}
        );
    },
            sub ($v, $c) {
        has_length(scalar keys %$v, $c) && all { is_integer($_) } values %$v;
    },
            constraints     => $lengths,
            without_context => 1;
};

subtest others => sub {
    correct
            constant_from                                                           => sub ($c) { fc->constant_from(1, 'a', undef) },
            sub ($v, $c) { !defined $v || $v eq '1' || $v eq 'a' }, without_context => 1;

    correct
            option                                                      => sub ($c) { fc->option(fc->nat, $c) },
            sub ($v, $c) { !defined $v || is_integer($v) }, constraints => fc->record({
                freq => fc->nat(5)->map(sub ($n) { $n + 1 })
            }),
            without_context => 1;

    correct
            oneof                                                             => sub ($c) { fc->oneof(fc->nat, fc->string) },
            sub ($v, $c) { is_integer($v) || is_string($v) }, without_context => 1;

    correct filter => sub ($c) {
        fc->nat->filter(sub ($n) { $n % 2 });
    },
            sub ($v, $c) { $v % 2 }, without_context => 1;

    correct chain => sub ($c) {
        fc->nat(9)->chain(sub ($n) { fc->tuple(fc->constant($n), fc->nat($n)) });
    },
            sub ($v, $c) { $v->[1] <= $v->[0] };

    correct chain_until => sub ($c) {
        fc->chain_until(
            fc->constant([]),
            sub ($v) {
                @$v < 5 ? fc->nat(9)->map(sub ($n) { [ @$v, $n ] }) : undef;
            }
        );
    },
            sub ($v, $c) { @$v == 5 };

    my ($depth, $tree);
    $depth = sub ($v) {
        ref $v ? 1 + (sort { $b <=> $a } map { $depth->($_) } @$v)[0] : 0;
    };

    correct 'letrec limited by max_depth' => sub ($c) {
        fc->letrec(sub ($tie) {
            +{
                tree => fc->oneof(
                    { max_depth => $c },
                    fc->nat,
                    fc->tuple($tie->('tree'), $tie->('tree'))
                )
            };
        })->{tree};
    },
            sub ($v, $c) { $depth->($v) <= $c },
            constraints     => fc->nat(4),
            without_context => 1;
};

done_testing;
