package testcases::Utils;
use warnings;
use strict;

use base qw(testcases::base);

sub test_utils_unicode_transparency {
    my $self=shift;

    use XAO::Utils;

    my @tests=(
        "qwerty",
        "smiley - \x{263a}",
        "\x90\x91\x92\x93",     # binary, non-unicode
    );

    foreach my $str (@tests) {
        my $got=XAO::Utils::t2hf($str);
        $self->assert($got eq $str,
                      "Got '$got' for '$str'");
    }
}

sub test_logprint_handler {
    my $self=shift;

    use XAO::Utils;

    my @log;
    XAO::Utils::set_logprint_handler(sub {
        push(@log,$_[0]);
    });
    my $olddebug=XAO::Utils::set_debug(1);
    dprint "Test1";
    eprint "Test2";
    dprint "Test3","Test4","Test5";

    $self->assert(@log == 3,
                  "Expected log to have 3 elements, has ".scalar(@log)." (".join(',',@log).")");
    $self->assert($log[0] =~ /Test1/,
                  "Expected first element to match /Test1/, got '$log[0]'");
    $self->assert($log[1] =~ /Test2/,
                  "Expected second element to match /Test2/, got '$log[1]'");
    $self->assert($log[2] =~ /Test3Test4Test5/,
                  "Expected third element to match /Test3Test4Test5/, got '$log[2]'");

    XAO::Utils::set_logprint_handler(undef);
    XAO::Utils::set_debug($olddebug);
}

sub test_fround {
    my $self=shift;

    use XAO::Utils qw(:math);

    my %matrix=(
        t1  => {
            num         => 33.415,
            prec        => 100,
            expect      => 33.42,
        },
        t2  => {
            num         => 33.41499,
            prec        => 100,
            expect      => 33.41,
        },
        t3  => {
            num         => 2.5,
            prec        => 1,
            expect      => 3,
        },
        t4  => {
            num         => 3.5,
            prec        => 1,
            expect      => 4,
        },
        t5  => {
            num         => 3.99999,
            prec        => 1,
            expect      => 4,
        },
        t6  => {
            num         => 3,
            prec        => 1,
            expect      => 3,
        },
        t7  => {
            num         => -900.00,
            prec        => 100,
            expect      => -900,
        },
        t8  => {
            num         => -1.456,
            prec        => 100,
            expect      => -1.46,
        },
        t9  => {
            num         => -1.456,
            prec        => 10,
            expect      => -1.5,
        },
        t10 => {
            num         => 12.345,
            prec        => 0.1,
            expect      => 10,
        },
        t11 => {
            num         => 18.345,
            prec        => 0.1,
            expect      => 20,
        },
        t12 => {
            num         => (7.42/0.8),
            prec        => 100,
            expect      => 9.28,
        },
        t13 => {
            num         => (-7.42/0.8),
            prec        => 100,
            expect      => -9.28,
        },
    );

    foreach my $test_id (keys %matrix) {
        my $num=$matrix{$test_id}->{num};
        my $prec=$matrix{$test_id}->{prec};
        my $got=fround($num,$prec);
        my $expect=$matrix{$test_id}->{expect};
        $self->assert($got == $expect,
                      "Wrong result for test $test_id (num=$num, prec=$prec, expect=$expect, got=$got)");
    }
}

sub test_html {
    my $self=shift;

    use XAO::Utils qw(:html);

    my $str;
    my $got;
    $str='\'"!@#$%^&*()_-=[]\<>?';
    $got=t2ht($str);
    $self->assert($got eq '\'"!@#$%^&amp;*()_-=[]\&lt;&gt;?',
                  "Wrong value from t2ht ($got)");

    $got=t2hq($str);
    $self->assert($got eq '\'%22!@%23$%25^%26*()_-%3d[]\%3c%3e%3f',
                  "Wrong value from t2hq ($got)");

    $got=t2hf($str);
    $self->assert($got eq '\'&quot;!@#$%^&amp;*()_-=[]\&lt;&gt;?',
                  "Wrong value from t2hf ($got)");
}

sub test_t2hj {
    my $self=shift;

    use XAO::Utils qw(:html);

    my %matrix=(
        'plain'                     => 'plain',
        q(John's)                   => q(John\\u0027s),
        q(John "Bloody" Baron)      => q(John \\"Bloody\\" Baron),
        q(C:\\Foo - John's "Files") => q(C:\\\\Foo - John\\u0027s \\"Files\\"),
        qq(Two\nTabbed\tLines)      => q(Two\\u000aTabbed\\u0009Lines),
        qq(smiley - \x{263a})       => qq(smiley - \x{263a}),
        qq(<script>)                => qq(\\u003cscript\\u003e),
    );
    foreach my $t (keys %matrix) {
        my $j=t2hj($t);
        $self->assert($j eq $matrix{$t},
                      "t2hj: for '$t' expected '$matrix{$t}', got '$j'");
    }
}

sub test_t2hq {
    my $self=shift;

    use XAO::Utils qw(:html);
    use Encode;

    my %matrix=(
        'plain'                     => 'plain',
        q(John's)                   => q(John's),
        q(John "Bloody" Baron)      => q(John%20%22Bloody%22%20Baron),
        q(C:\\Foo - John's "Files") => q(C:\Foo%20-%20John's%20%22Files%22),
        qq(Two\nTabbed\tLines)      => q(Two%0aTabbed%09Lines),
        qq(smiley - \x{263a})       => q(smiley%20-%20%e2%98%ba),
        # binary
        Encode::encode('UTF-8',qq(smiley - \x{263a}))   => q(smiley%20-%20%e2%98%ba),
    );
    foreach my $t (keys %matrix) {
        my $j=t2hq($t);
        $self->assert($j eq $matrix{$t},
                      "t2hq: for '$t' expected '$matrix{$t}', got '$j'");
    }
}

sub test_args {
    my $self=shift;

    use XAO::Utils qw(:args);

    my $args;

    $args=get_args(a => 1, b => 2);
    $self->assert($args->{a} == 1 && $args->{b} == 2,
                  "get_args - can't parse a hash");

    $args=get_args([a => 2, b => 3]);
    $self->assert($args->{a} == 2 && $args->{b} == 3,
                  "get_args - can't parse an 'arrayed' hash");

    $args=get_args({a => 3, b => 4});
    $self->assert($args->{a} == 3 && $args->{b} == 4,
                  "get_args - can't parse a hash reference");

    my %a=(aa => 1, bb => '');
    my %b=(bb => 2, cc => undef);
    my %c=(cc => 3, dd => 3);
    my $r=merge_refs(\%a,\%b,\%c);
    $self->assert($a{aa} == 1 && $a{bb} eq '' &&
                  $b{bb} == 2 && !defined($b{cc}) &&
                  $c{cc} == 3 && $c{dd} == 3 &&
                  $r->{aa} == 1 && $r->{bb} == 2 &&
                  $r->{cc} == 3 && $r->{dd} == 3 &&
                  scalar(keys %$r) == 4,
                  "merge_refs doesn't work right");
}

sub test_keys {
    my $self=shift;

    use XAO::Utils qw(:keys);

    for(1..100000) {
        my $key=generate_key();
        ### dprint "key=$key";
        $self->assert(($key && $key =~ /^[A-Z][0-9A-Z]{7}$/ && $key !~ /^[0-9]+$/) ? 1 : 0,
                      "Wrong key generated ($key)");
    }

    my $key=repair_key('01V34567');
    $self->assert($key eq 'OIU3456I',
                  "repair_key returned wrong value for 01V34567 ($key)");

    foreach my $length (1, 2, 8, 20, 26) {
        my $key = generate_key($length);
        $self->assert($key =~ /^[A-UW-Z][2-689A-UW-Z]*$/ && length($key) == $length,
                      "Wrong key generated for length $length ($key)");
    }
}

###############################################################################

sub test_repair_key {
    my $self = shift;

    use XAO::Utils qw(:keys);

    my @tests = (
        # key, length, expected
        [ '10qwexcv',           undef,  'IOQWEXCU' ],
        [ '10qwexcv',           8,      'IOQWEXCU' ],
        [ '10qwexcv',           0,      'IOQWEXCU' ],
        [ '10qwexcv',           7,      undef ],
        [ '10qwexcv',           9,      undef ],
        [ " 10qw excv\r\n",   undef,  'IOQWEXCU' ],
        [ " 10qw excv\r\n",   8,      'IOQWEXCU' ],
        [ 'v',                  undef,  'U' ],
        [ '0',                  undef,  'O' ],
        [ '0',                  1,      'O' ],
        [ 'a0v17' x 5,          undef,  'AOUII' x 5 ],
        [ 'a0v17' x 5,          25,     'AOUII' x 5 ],
        [ 'a0v17' x 5,          8,      undef ],
        [ '',                   undef,  undef ],
        [ " \r\n\t",         undef,  undef ],
        [ undef,                undef,  undef ],
        [ undef,                8,      undef ],
    );

    foreach my $test (@tests) {
        my ($key, $length, $expect) = @$test;

        my $got = repair_key($key, $length);

        my ($key_text, $length_text, $expect_text, $got_text) =
            map { defined $_ ? "'$_'" : 'undef' } ($key, $length, $expect, $got);

        $self->assert($got_text eq $expect_text,
                      "Expected $expect_text, got $got_text for repair_key($key_text, $length_text)");
    }

    # Generated keys must never be altered
    #
    foreach my $length (1, 8, 20, 26) {
        for(1 .. 1000) {
            my $key = generate_key($length);

            foreach my $got (repair_key($key), repair_key($key, $length), repair_key(lc($key), $length)) {
                $self->assert(defined $got && $got eq $key,
                              "Generated key '$key' was changed by repair_key to '" . ($got // 'undef') . "'");
            }
        }
    }
}

###############################################################################

# Keys must not depend on the state of perl's built-in random generator.

sub test_keys_srand {
    my $self = shift;

    use XAO::Utils qw(:keys);

    srand(12345);
    my $key1 = generate_key();

    srand(12345);
    my $key2 = generate_key();

    srand();

    $self->assert($key1 ne $key2,
                  "Same key generated after the same srand ($key1)");
}

###############################################################################

# Forked processes inherit the state of the parent, they must still
# generate different keys.

sub test_keys_fork {
    my $self = shift;

    use XAO::Utils qw(:keys);
    use POSIX ();

    # Making sure generators are initialized in the parent
    #
    rand();
    generate_key();

    my $children = 10;
    my $per_child = 5;
    my %seen;

    for my $child (1 .. $children) {
        pipe(my $reader, my $writer) || die "Can't create a pipe: $!";

        my $pid = fork;
        defined $pid || die "Can't fork: $!";

        # Using _exit to avoid running parent's destructors and END blocks
        #
        if(!$pid) {
            my $ok = eval {
                syswrite($writer, join('', map { generate_key() . "\n" } (1 .. $per_child)));
            };
            POSIX::_exit($ok ? 0 : 1);
        }

        close($writer);
        while(my $key = <$reader>) {
            chomp($key);
            ++$seen{$key};
        }
        close($reader);

        waitpid($pid, 0);
        $self->assert($? == 0, "Child $child failed ($?)");
    }

    my $expect = $children * $per_child;
    my $got = scalar(keys %seen);
    $self->assert($got == $expect,
                  "Expected $expect different keys from forked processes, got $got");
}

1;
