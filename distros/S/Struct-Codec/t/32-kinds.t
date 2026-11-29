#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Scalar::Util qw(refaddr blessed reftype);
use B ();
use Struct::Codec qw(struct_encode struct_decode);

# THE KINDS THAT ARE NOT DATA, shared, nested, blessed and in quantity, and
# still working: a regexp still matches, a tie still answers.

sub rt { struct_decode(struct_encode($_[0])) }

# Test names below quote wide patterns and subjects, so the TAP handles take
# characters rather than warning about every one.
{
    my $tb = Test::More->builder;
    binmode($_, q{:encoding(UTF-8)}) for $tb->output, $tb->failure_output, $tb->todo_output;
}

# ---- regexps: every flag, and they still match ------------------------------------
#
# Below 5.12 a regexp has no SV type of its own and the codec refuses the
# kind outright, so the whole section is skipped there.
SKIP: {
    skip 'a regexp needs perl 5.12 or later', 1 if $] < 5.012;
    my @res = (qr/a.c/, qr/a.c/i, qr/a . c/x, qr/a.c/s, qr/^a/m, qr/a.c/ims,
               qr/(?<n>a)/, qr/\d+/, qr/\x{263a}/, qr/caf\x{e9}/i, qr/[[:alpha:]]+/,
               qr/a|b|c/, qr/(a)(b)?/, qr//, qr/\Q.*\E/);
    push @res, eval 'qr/(a)/n' if $] >= 5.022;
    push @res, eval 'qr/\w/aa', eval 'qr/\w/u', eval 'qr/\w/l' if $] >= 5.014;

    my %probe = ('a.c' => "xAbCx", 'caf' => "CAF\x{c9}", '\d' => 'ab12cd', '\w' => "\x{e9}");
    for my $re (@res) {
        my $o = rt($re);
        is(ref $o, 'Regexp', "$re comes back a Regexp");
        is("$o", "$re", '...stringifying the same');
        for my $subject ("abc", "a\nc", "ABC", "xxaxx", "x\x{263a}y", "caf\x{e9}", "ab12cd", "\x{e9}", "") {
            my @orig = $subject =~ $re;
            my @back = $subject =~ $o;
            next unless @orig || @back;
            my $shown = length $subject > 6 ? substr($subject, 0, 6) . '..' : $subject;
            is_deeply(\@back, \@orig, "...and matching '$shown' the same way");
        }
    }

    my $shared = qr/shared/i;
    my $o = rt([$shared, { r => $shared }, [$shared]]);
    is(refaddr($o->[0]), refaddr($o->[1]{r}), 'a regexp shared three ways is one regexp');
    is(refaddr($o->[0]), refaddr($o->[2][0]), '...all three');

    my $sub = bless qr/sub/, 'My::Re';
    my $so = rt($sub);
    is(blessed($so), 'My::Re', 'a regexp blessed into a subclass keeps it');
    ok('a sub b' =~ $so, 'and still matches');

    my $many = rt([ map { qr/n$_/ } 1 .. 200 ]);
    is(scalar @$many, 200, 'two hundred regexps decode');
    ok("n150" =~ $many->[149], '...and the 150th matches n150');
    ok("n150" !~ $many->[148], '...and not the 149th');
}

# ---- ties: still answering, and their object shared ---------------------------------
{
    require Tie::Hash; require Tie::Array; require Tie::Scalar;
    tie my %th, 'Tie::StdHash';  %th = (x => 1, y => 2);
    tie my @ta, 'Tie::StdArray'; @ta = (1, 2, 3);
    tie my $ts, 'Tie::StdScalar'; $ts = 'sv';

    my $o = rt({ h => \%th, a => \@ta, s => \$ts, both => [\%th, \%th] });
    ok(tied %{ $o->{h} }, 'a tied hash comes back tied');
    is(ref tied %{ $o->{h} }, 'Tie::StdHash', '...to the same class');
    is_deeply({ %{ $o->{h} } }, { x => 1, y => 2 }, '...and answers what the object holds');
    ok(tied @{ $o->{a} }, 'a tied array comes back tied');
    is_deeply([ @{ $o->{a} } ], [1, 2, 3], '...and answers');
    ok(tied ${ $o->{s} }, 'a tied scalar comes back tied');
    is(${ $o->{s} }, 'sv', '...and answers');
    is(refaddr(tied %{ $o->{both}[0] }), refaddr(tied %{ $o->{both}[1] }),
       'one tied hash referenced twice comes back as two ties to ONE object');
    $o->{both}[0]{z} = 3;
    is($o->{both}[1]{z}, 3, '...so a write through one shows through the other');

    # a tie whose object is a plain hash of state, nested inside data
    {
        package Counter;
        sub TIESCALAR { my ($c, $n) = @_; bless { n => $n }, $c }
        sub FETCH { $_[0]{n}++ }
        sub STORE { $_[0]{n} = $_[1] }
    }
    tie my $ctr, 'Counter', 10;
    my $c = rt([ \$ctr, \$ctr ]);
    is(${ $c->[0] }, 10, 'a stateful tie comes back with its state');
    is(${ $c->[1] }, 11, '...shared: the second read through the other slot continues the count');

    # A tied scalar in two slots, its tie object shared too: the object is
    # decoded inside the scalar, and both must stay findable.
    tie my $tw, 'Tie::StdScalar', 'twice';
    my $tobj = tied $tw;
    my $two  = sub { \@_ }->($tw, $tw);
    my $back = eval { rt([ $two, $tobj ]) };
    is($@, '', 'a tied scalar aliased in two slots, with its tie object shared, decodes');
    is(refaddr(\$back->[0][0]), refaddr(\$back->[0][1]), '...as one scalar in both slots');
    is(refaddr(tied ${ \$back->[0][0] }), refaddr($back->[1]), '...tied to the one object');
    is($back->[0][1], 'twice', '...which answers');
}

# ---- subs by name: identity, and shared ------------------------------------------------
{
    sub named_one { 'one' }
    sub named_two { 'two' }
    my $o = rt({ a => \&named_one, b => \&named_one, c => \&named_two, list => [ \&named_one ] });
    is(refaddr($o->{a}), refaddr(\&named_one), 'a named sub comes back as THAT sub');
    is(refaddr($o->{b}), refaddr($o->{a}), '...and shared references to it are one');
    is($o->{c}->(), 'two', 'a second sub is itself');
    is($o->{list}[0]->(), 'one', 'and inside a list');

    my $err = '';
    my $bytes = struct_encode(\&named_one);
    {
        no strict 'refs';
        no warnings 'redefine';
        local *{'main::named_one'};
        delete $main::{named_one};
    }
    eval { struct_decode($bytes); 1 } or $err = $@;
    like($err, qr/named_one/, 'a sub by name that no longer exists is an error naming it');
    { no strict 'refs'; *{'main::named_one'} = sub { 'one' } }
}

# ---- subs by source, under $Struct::Codec::Eval -------------------------------------------
{
    my $bytes = struct_encode({ f => sub { 6 * 7 }, g => [ sub { join '-', @_ } ] });
    my $err = q{};
    {
        local $Struct::Codec::Eval = 0;
        eval { struct_decode($bytes); 1 } or $err = $@;
    }
    like($err, qr/Eval/, q{with $Struct::Codec::Eval false a sub by source is refused});

    {
        local $Struct::Codec::Eval = 1;
        my $o = struct_decode($bytes);
        is($o->{f}->(), 42, 'with it, the sub runs');
        is($o->{g}[0]->(1, 2), '1-2', '...with arguments');
    }
    {
        my @seen;
        local $Struct::Codec::Eval = sub { push @seen, $_[0]; return sub { 'from the evaluator' } };
        my $o = struct_decode($bytes);
        is($o->{f}->(), 'from the evaluator', 'a coderef Eval decides what a source becomes');
        is(scalar @seen, 2, q{...and saw both sources});
        # in whichever order the hash walked them: key order is per hash
        is(scalar(grep { /6 \* 7|42/ } @seen), 1, q{...one of which read as the first sub});
        is(scalar(grep { /join/ } @seen), 1, q{...and the other as the second});
    }

    my $lex = 3;
    $err = '';
    eval { struct_encode(sub { $lex }); 1 } or $err = $@;
    like($err, qr/closure/, 'a closure over a lexical is refused on encode');
    ok(eval { struct_encode(sub { my $y = 1; $y }); 1 }, 'while a sub with only its own lexicals is fine');
}

# ---- globs and handles ------------------------------------------------------------------------
{
    my $o = rt({ out => \*STDOUT, err => \*STDERR, both => [\*STDOUT, \*STDOUT] });
    is(refaddr($o->{out}), refaddr(\*STDOUT), '\\*STDOUT comes back as the real STDOUT glob');
    is(refaddr($o->{err}), refaddr(\*STDERR), 'and STDERR');
    is(refaddr($o->{both}[0]), refaddr($o->{both}[1]), 'shared references to it are one');
    ok(defined fileno($o->{out}), 'and it is open');

    open my $fh, '<', $0 or die "$0: $!";
    my $first = <$fh>;
    seek $fh, 0, 0;
    my $h = eval { rt($fh) };
    SKIP: {
        skip "handles by descriptor not carried: $@", 3 unless $h;
        ok(ref $h, 'a lexical handle comes back');
        isnt(fileno($h), fileno($fh), '...as its own descriptor');
        is(scalar <$h>, $first, '...on the same file');
        close $h;
        ok(defined fileno($fh), 'and closing the copy leaves the original open');
    }
}

# ---- the edges of each kind -------------------------------------------------------------------
# Flags no other test writes, names that have gone, handles that are not open.
sub err_of {
    my ($code) = @_;
    local $@;
    return eval { $code->(); 1 } ? '' : $@;
}

# regexps: /p and /a, and class Regexp holding something that is not one
SKIP: {
    skip 'no regexp SVs before 5.12', 9 if $] < 5.012;
    my $p = rt(qr/ab/p);
    is((re::regexp_pattern($p))[1], 'p', 'a regexp under /p keeps it');
    my $a = rt(qr/\d/a);
    is((re::regexp_pattern($a))[1], 'a', 'and one under /a');
    ok("\x{663}" !~ $a, '...which still refuses a digit outside ASCII');

    my $h = rt(bless { k => 1 }, 'Regexp');
    is(ref $h, 'Regexp', 'a hash blessed into Regexp comes back blessed');
    is_deeply({ %$h }, { k => 1 }, '...as the hash it was');
    my $s = do { my $v = 'not a pattern'; bless \$v, 'Regexp' };
    my $sb = rt($s);
    is(ref $sb, 'Regexp', 'a scalar blessed into Regexp is an object too');
    is($$sb, 'not a pattern', '...holding its string');
    my $re = rt([ qr/x/, bless({}, 'Regexp') ]);
    is(reftype($re->[0]), 'REGEXP', 'while a real regexp beside one is still a regexp');
    is(reftype($re->[1]), 'HASH', '...and the hash a hash');
}

# A regexp that will not compile is refused with $@ and the byte; a __DIE__
# handler can make $@ an object, which is stringified.
{
    my $bad = "S1\x08\x28\x2E\x02(\x00";
    my $plain = err_of(sub { struct_decode($bad) });
    like($plain, qr/^Struct::Codec: Unmatched \( in regex.* at byte 8 /s, 'a regexp that does not compile is refused with its reason');
    {
        package Rx::Err;
        use overload '""' => sub { $_[0]{text} }, fallback => 1;
    }
    my $caught;
    for my $text ('an object', '') {
        my $err = do {
            # only the engine's croak becomes an object, not the decoder's
            my $n = 0;
            local $SIG{__DIE__} = sub { die bless { text => $text }, 'Rx::Err' unless $n++; die @_ };
            err_of(sub { struct_decode($bad) });
        };
        like($err, qr/^Struct::Codec: \Q$text\E at byte 8 /, "an exception object as the reason is its string" . ($text eq '' ? ', even an empty one' : ''));
    }
    my $noeol = do {
        my $n = 0;
        local $SIG{__DIE__} = sub { die bless({}, 'Rx::Plain') unless $n++; die @_ };
        err_of(sub { struct_decode($bad) });
    };
    like($noeol, qr/^Struct::Codec: Rx::Plain=HASH\(0x[0-9a-f]+\) at byte 8 /, 'and one with no string of its own is its class and address');
}

# subs: the anonymous XSUB, and the ones with no name left to carry
{
    like(err_of(sub { struct_encode(sub () { 42 }) }), qr/cannot encode a anonymous XSUB/,
         'a constant anonymous sub is an XSUB, and refused by name');

    # its package undefined, or deleted, after the sub was taken
    { package Gone::Undef; sub f { 'undef' } }
    my $u = \&Gone::Undef::f;
    { no strict 'refs'; undef %{'Gone::Undef::'}; }
    like(err_of(sub { struct_encode($u) }), qr/^Struct::Codec: cannot encode a named sub whose package no longer exists/,
         'a named sub whose package was undefined is refused');
    { package Gone::Deleted; sub g { 'deleted' } }
    my $d = \&Gone::Deleted::g;
    delete $Gone::{'Deleted::'};
    like(err_of(sub { struct_encode($d) }), qr/whose package no longer exists/,
         'and one whose package was deleted');
    is($d->(), 'deleted', '...which still runs where it is');
}

# A lexical sub's name finds nothing from outside, or a package sub of that
# name, so a `state sub` is carried as its source. Perl clones every `my sub`,
# so one is refused as a closure.
SKIP: {
    skip 'lexical subs need 5.18', 5 if $] < 5.018;
    my $code = q{
        no warnings;
        use feature qw(lexical_subs state);
        sub shadowed { 'the package sub' }
        state sub shadowed { 'the lexical sub' }
        my sub mine { 'a my sub' }
        (\&shadowed, \&mine);
    };
    my ($lex, $mine) = eval $code or die $@;
    my $bytes = struct_encode($lex);
    unlike($bytes, qr/main::shadowed/, 'a lexical sub is not written by name');
    is(struct_decode($bytes)->(), 'the lexical sub', '...and comes back as itself, not the package sub');
    is(main::shadowed(), 'the package sub', '...which is still there');
    like(err_of(sub { struct_encode($mine) }), qr/closure/, 'a my sub, which perl clones, is refused as a closure');
    unlike(err_of(sub { struct_encode($mine) }), qr/main::mine/, '...and never written by a name');
}

# $Struct::Codec::Eval: the shapes it can take besides true, false and code
{
    my $bytes = struct_encode(sub { 'by source' });
    {
        local $Struct::Codec::Eval = { any => 'true reference' };
        is(struct_decode($bytes)->(), 'by source', 'a true Eval that is no code reference evaluates');
    }
    {
        local $Struct::Codec::Eval = sub { [] };
        like(err_of(sub { struct_decode($bytes) }), qr/the source did not produce a sub/,
             'an evaluator that returns some other reference is refused');
    }
    {
        local $Struct::Codec::Eval = sub { 5 };
        # $@ from before is not the evaluator's reason
        eval { die "stale\n" };
        like(err_of(sub { struct_decode($bytes) }), qr/the source did not produce a sub/,
             'and one that returns no reference, whatever $@ held before');
    }
    {
        local $Struct::Codec::Eval = sub { die "evaluator says no\n" };
        is(err_of(sub { struct_decode($bytes) }), "evaluator says no\n", "an evaluator's exception is its own");
    }
    my $source = '{ ;; ]';                        # does not compile
    my $bad = "S1\x08\x28\x33" . chr(2 * length $source) . $source;
    like(err_of(sub { struct_decode($bad) }), qr/^Struct::Codec: syntax error/, 'a source that does not compile says why');
    {
        # put back the same glob: the lookup makes a new one in its place
        my $glob = delete $Struct::Codec::{Eval};
        like(err_of(sub { struct_decode($bytes) }), qr/needs \$Struct::Codec::Eval/,
             'with the variable gone altogether, a sub by source is refused');
        $Struct::Codec::{Eval} = $glob;
    }
    is(struct_decode($bytes)->(), 'by source', 'and with it back, allowed again');
}

# globs: names that have gone, names that are wide, and handles that are not
# open or have no descriptor
{
    no strict 'refs';
    # the package freed: the glob has no stash
    my $freed = \*{'Glob::Freed::x'};
    delete $Glob::{'Freed::'};
    like(err_of(sub { struct_encode($freed) }), qr/cannot encode a GLOB that has no name and no open filehandle/,
         'a glob whose package was freed, and no handle, is refused');
    # the package undefined: the stash has no name
    my $undef = \*{'Glob::Undef::y'};
    undef %{'Glob::Undef::'};
    like(err_of(sub { struct_encode($undef) }), qr/GLOB that has no name/, 'and one whose package was undefined');

    # deleted from its package, but with a handle open: its descriptor
    my $del = \*{'Glob::Live::fh'};
    open $del, '<', $0 or die "$0: $!";
    delete $Glob::Live::{fh};
    my $back = rt($del);
    ok(defined fileno($back), 'a deleted glob with a handle open comes back by descriptor');
    isnt(fileno($back), fileno($del), '...a descriptor of its own');
    close $back;
    # and one whose name now finds a different glob
    my $old = \*{'Glob::Live::again'};
    open $old, '<', $0 or die "$0: $!";
    delete $Glob::Live::{again};
    *{'Glob::Live::again'} = \'a new glob by the old name';
    $back = rt($old);
    isnt(refaddr($back), refaddr(\*{'Glob::Live::again'}), 'a glob whose name finds another glob is not taken for it');
    ok(defined fileno($back), '...and comes back by its descriptor');
    close $back; close $old; close $del;

    my $wide = \*{"main::gl\x{f6}b_\x{263A}"};
    my $wb = rt($wide);
    is(refaddr($wb), refaddr($wide), 'a glob with a wide name is found again by it');
    is(*{$wb}{NAME}, "gl\x{f6}b_\x{263A}", '...the name intact');

    open my $closed, '<', $0 or die "$0: $!";
    close $closed;
    like(err_of(sub { struct_encode($closed) }), qr/GLOB that has no name and no open filehandle/,
         'a lexical handle that has been closed is refused');
    like(err_of(sub { struct_encode(*$closed{IO}) }), qr/cannot encode a IO that is not open/,
         'and so is its IO');
    my $buf = 'in memory';
    open my $mem, '<', \$buf or die $!;
    like(err_of(sub { struct_encode($mem) }), qr/GLOB that has no name and no open filehandle/,
         'a handle on a string has no descriptor, and is refused');
    like(err_of(sub { struct_encode(*$mem{IO}) }), qr/IO that is not open/, 'and so is its IO');

    # a nameless glob copied into a slot: its descriptor
    open my $fh, '<', $0 or die "$0: $!";
    my $copy = *$fh;
    my $o = rt([ $copy ]);
    is(ref \$o->[0], 'GLOB', 'a lexical handle copied into a slot comes back a glob in the slot');
    ok(defined fileno($o->[0]), '...open on a descriptor of its own');
    close $o->[0];
}

# each mode a handle is reopened in
{
    require File::Temp;
    my ($tfh, $tmp) = File::Temp::tempfile(UNLINK => 1);
    print {$tfh} "line\n";
    close $tfh;

    open my $app, '>>', $tmp or die "$tmp: $!";
    my $a = rt($app);
    print {$a} "appended\n";
    close $a;
    open my $rw, '+<', $tmp or die "$tmp: $!";
    my $r = rt($rw);
    is(scalar <$r>, "line\n", 'a read-write handle comes back reading');
    close $r; close $rw; close $app;
    open my $check, '<', $tmp or die $!;
    is(join('', <$check>), "line\nappended\n", 'and an append handle comes back appending');
    close $check;

    SKIP: {
        my ($one, $two);
        my $paired = eval {
            require Socket;
            socketpair($one, $two, Socket::AF_UNIX(), Socket::SOCK_STREAM(), 0);
        };
        skip 'no socketpair', 1 unless $paired;
        my $s = rt($one);
        syswrite $s, "over\n";
        is(scalar <$two>, "over\n", 'a socket comes back a socket, both ways');
        close $s;
    }
}

# a format whose glob outlives its package's name ($keep holds it; freed,
# perl would point the format at __ANON__)
{
    no strict 'refs';
    eval "package Fmt::Gone;\nformat NAMED =\n.\n1" or die $@;
    my $fm   = *{'Fmt::Gone::NAMED'}{FORMAT};
    my $keep = \*{'Fmt::Gone::NAMED'};
    undef %{'Fmt::Gone::'};
    like(err_of(sub { struct_encode($fm) }), qr/cannot encode a FORMAT with no name/,
         'a format whose package was undefined is refused');
}

# an object whose package was undefined after the bless
{
    no strict 'refs';
    my $o = bless {}, 'Class::Undefined';
    undef %{'Class::Undefined::'};
    like(err_of(sub { struct_encode($o) }), qr/cannot encode a reference blessed into an anonymous stash/,
         'an object whose package was undefined is refused');
}

# a package with a UTF-8 name: a class, a sub and a glob in it
{
    my $pkg = "Wide::Pk\x{e9}g\x{3bb}";   # a letter past Latin-1, so the name is UTF-8
    eval qq{
        use utf8;
        package $pkg;
        sub named { 'found by a wide name' }
        our \$there = 1;
        1;
    } or die $@;
    no strict 'refs';
    my $obj = bless { k => 1 }, $pkg;
    my $o = rt({ obj => $obj, sub => \&{"${pkg}::named"}, glob => \*{"${pkg}::there"} });
    is(ref $o->{obj}, $pkg, 'an object in a package with a wide name keeps its class');
    is($o->{sub}->(), 'found by a wide name', 'a sub in it is found again by name');
    is(refaddr($o->{sub}), refaddr(\&{"${pkg}::named"}), '...as that very sub');
    is(refaddr($o->{glob}), refaddr(\*{"${pkg}::there"}), 'and a glob in it is that glob');
    {
        package Wide::Frozen;
        sub THAW { my ($class, undef, $v) = @_; bless { v => $v }, $class }
    }
    @{"${pkg}::ISA"} = ('Wide::Frozen');
    *{"${pkg}::FREEZE"} = sub { $_[0]{k} };
    my $f = rt($obj);
    is(ref $f, $pkg, 'a frozen object in it is thawed by its class');
    is($f->{v}, 1, '...from the values FREEZE gave');
}

# \undef, \!!1 and \!!0 refer to immortals, which are never tracked
{
    my $o = rt([ \undef, \undef, \!!1, \!!0 ]);
    ok(!defined ${ $o->[0] } && !defined ${ $o->[1] }, 'a reference to undef, twice');
    ok(${ $o->[2] } && !${ $o->[3] }, 'and to true and false');
}

# a value read through get magic: a tied hash's element, passed by alias
{
    require Tie::Hash;
    tie my %t, 'Tie::StdHash';
    @t{qw(s i f)} = ('string', 42, 1.5);
    my $enc = sub { struct_decode(struct_encode($_[0])) };
    is($enc->($t{s}), 'string', 'a string read through magic');
    my $i = $enc->($t{i});
    is($i, 42, 'an integer read through magic');
    ok(B::svref_2object(\$i)->FLAGS & B::SVf_IOK(), '...is an integer');
    my $f = $enc->($t{f});
    is($f, 1.5, 'a float read through magic');
    ok(B::svref_2object(\$f)->FLAGS & B::SVf_NOK(), '...is a float');
}

# a hash value that is the same scalar as an array element before it
{
    my %h = (k => 'by key', "w\x{263A}" => 'by wide key');
    my $al = sub { \@_ }->($h{k}, $h{"w\x{263A}"});
    my $o = rt([ $al, \%h ]);
    is(refaddr(\$o->[1]{k}), refaddr(\$o->[0][0]), 'a hash value aliased to an array element before it is one scalar');
    is(refaddr(\$o->[1]{"w\x{263A}"}), refaddr(\$o->[0][1]), '...under a wide key too');
    $o->[0][0] = 'changed';
    is($o->[1]{k}, 'changed', '...so a write through one shows through the other');
}

# ---- all of them at once, twice, identically -------------------------------------------------
{
    tie my %th, 'Tie::StdHash'; $th{k} = 'v';
    my $everything = {
        tie => \%th,
        sub => \&named_two,
        glob => \*STDIN,
        data => [1, 'two', { three => 3 }],
        obj => bless({ n => 1 }, 'Holder'),
    };
    # the regexp kinds only where this perl has them
    if ($] >= 5.012) { $everything->{re} = qr/x/i; $everything->{obj}{re} = qr/y/ }
    my $b1 = struct_encode($everything);
    my $b2 = struct_encode(struct_decode($b1));
    # not byte-identical: hash iteration order is perturbed per hash by perl
    is(length $b2, length $b1, q{a structure of every kind re-encodes to the same size});
    my $o = struct_decode($b2);
    is(ref $o->{re}, 'Regexp', 'and the regexp is there') if $] >= 5.012;
    ok(tied %{ $o->{tie} }, 'the tie');
    is($o->{sub}->(), 'two', 'the sub');
    is(refaddr($o->{glob}), refaddr(\*STDIN), 'the glob');
    is(blessed($o->{obj}), 'Holder', 'the object');
    ok('yy' =~ $o->{obj}{re}, 'and a regexp inside it') if $] >= 5.012;
}

done_testing;
