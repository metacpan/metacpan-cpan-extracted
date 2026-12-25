use v5.36;
use utf8;
use Test2::V0;
use Test2::Tools::FastCheck;

# Everything generated or shrunk by string_matching has to match the regex,
# according to the regex engine of Perl itself.

my @regexes = (
    qr/\A\z/,
    qr/\Aabc\z/,
    qr/^a|b$/,
    qr/x/,
    qr/^(?:a|bc|)$/,
    qr/^[a-c]{3}$/,
    qr/^[^a-y\d\s]$/,
    qr/^a{2,4}$/,
    qr/^a{3,}$/,
    qr/^a{0,}b?$/,
    qr/^.$/,
    qr/^.$/s,
    qr/^\w\W\d\D\s\S$/,
    qr/^\h\H\v\V$/,
    qr/^\R$/,
    qr/^\N$/,
    qr/^[\w.-]+\@[a-z]+\.(?:com|org)$/,
    qr/^\x41\x{263a}\101\o{102}\N{U+1F431}\cA\e$/,
    qr/^\t\n\r\f\a\0$/,
    qr/^\.\*\[\]\/\\$/,
    qr/^[\]\\\-a]$/,
    qr/^[]a]$/,
    qr/^[a\-z]$/,
    qr/^[+--]$/,
    qr/^[[:alpha:]][[:digit:]][[:^space:]]$/,
    qr/^[[:upper:]_-]+$/,
    qr/^\p{Lu}\p{Han}\P{L}$/,
    qr/^\p{Script=Greek}+$/,
    qr/^[\p{Hiragana}ー]+$/,
    qr/^\pL\p{^L}$/,
    qr/^(?<year>\d{4})-(?'month'\d{2})$/,
    qr/^(?|a(b)|c(d))$/,
    qr/^(a)(?:b)((c))$/,
    qr/^ a \s b   # comment
        [ ] c $/x,
    qr/^ [ a b ] $/xx,
    qr/^a(?#comment)b$/,
    qr/^a(?s).b$/,
    qr/^(?s:.)(?-s:.)$/,
    qr/^(?^:a.)$/s,
    qr/^a$/m,
    qr/^a{ 1, 3 }$/,
    qr/^a+?b*?$/,
    qr/^(?:(?:a{2}){2}b)+$/,
    qr/^é+ü$/,
);

for my $regex (@regexes) {
    my $name = $regex =~ s/\n/\\n/gr;
    my $arb  = eval { fc->string_matching($regex) } or do {
        fail $name;
        diag $@;
        next;
    };

    ok lives {
        fc->assert(
            fc->property(
                $arb,
                fc->nat(9),
                sub ($s, $choice) {
                    die 'generated: ' . fc->stringify($s) . "\n" if $s !~ $regex;

                    my $current = $arb->generate(fc_random($choice), undef);

                    for (1 .. 15) {
                        my @shrunk =
                            $arb->shrink($current->value_, $current->context)->take(6)->to_list
                            or last;

                        for (@shrunk) {
                            die 'shrunk: ' . fc->stringify($_->value_) . "\n"
                                if $_->value_ !~ $regex;
                        }

                        $current = $shrunk[ $choice % @shrunk ];
                    }

                    return;
                }
            ),
            num_runs => 40
        );
    }, $name or diag $@;
}

sub fc_random ($seed) {
    return Test2::Tools::FastCheck::Random->new(
        Test2::Tools::FastCheck::Random::XorShift128Plus->new($seed)
    );
}

subtest 'length' => sub {
    ok !(grep { length > 5 }
        fc->sample(fc->string_matching(qr/^[a-z]*$/, max_length => 5), 300)), 'max_length';
    ok !(grep { length > 6 }
        fc->sample(fc->string_matching(qr/^(?:ab|cd)*$/, max_length => 6), 300)),
       'max_length with groups';
};

subtest unsupported => sub {
    my %unsupported = (
        'the flag i'                 => [ qr/a/i, qr/(?i)a/, qr/(?i:a)/ ],
        'lookaheads and lookbehinds' => [ qr/a(?=b)/, qr/a(?!b)/, qr/(?<=a)b/, qr/(?<!a)b/ ],
        'backreferences'             => [ qr/(a)\1/, qr/(a)\g1/, qr/(?<x>a)\k<x>/ ],
        'possessive quantifiers'     => [ qr/a++b/ ],
        'the escape sequence \b'     => [ qr/a\b/ ],
    );

    for my $what (sort keys %unsupported) {
        like dies { fc->string_matching($_) },
             qr/^\Qfc->string_matching does not support $what\E.* at \Q$0\E line/, "$_"
                for @{ $unsupported{$what} };
    }

    like dies { fc->string_matching('a+') },
         qr/^fc->string_matching expects a regex built by qr/, 'a string';
};

done_testing;
