use Test2::V0;
use Test2::Plugin::SubtestFilter;

ok 1;
subtest 'a' => sub {
    ok 1;
    subtest 'child' => sub {
        ok 1;
        subtest 'leaf' => sub { ok 1 };
    };
    subtest 'other' => sub { ok 1 };
};
subtest 'a b' => sub { ok 1 };
subtest 'x' => sub {
    ok 1;
    subtest 'a' => sub { ok 1; subtest 'deep' => sub { ok 1 } };
};
subtest 'test0' => sub { ok 1 };

subtest 'quotes' => sub {
    ok 1;
    subtest "'" => sub { ok 1 };
    subtest 'say "x"' => sub { ok 1 };
};

subtest 'comments' => sub {
    ok 1;
    # subtest fake => sub {};
    # }
    my $text = "subtest fake => sub {};";
    subtest 'real' # a comment inside the declaration
        => sub { ok 1 };
};

subtest 'apostrophe' => sub {
    ok 1;
    # don't
    subtest 'real' => sub { ok 1 };
};

subtest 'docs' => sub {
    ok 1;
=head1 Example

subtest example => sub {};
} "

=cut
    subtest 'real' => sub { ok 1 };
};

subtest 'hash' => sub {
    my @array = ('#');
    my $s = 'x';
    ok 1;
    # Keep each declaration on the same line as the hash.
    my $str = "#"; subtest 'string' => sub { ok 1 };
    my $single = '#'; subtest 'single' => sub { ok 1 };
    my $quoted = q{#}; subtest 'quoted' => sub { ok 1 };
    my $last = $#array; subtest 'array' => sub { ok 1 };
    $s =~ m#x#; subtest 'match' => sub { ok 1 };
    $s =~ s#x#y#; subtest 'replace' => sub { ok 1 };
    $s =~ /#/; subtest 'slash' => sub { ok 1 };
    my $braced = qr{#}; subtest 'braced' => sub { ok 1 };
    $s =~ s/#/x/; subtest 'substitution' => sub { ok 1 };
    my $re = qr/#/; subtest 'compiled' => sub { ok 1 };
};

done_testing;
