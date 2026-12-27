use v5.40;
use Test2::V1 -ipP;
use blib;
use Xeno::Version;
use Xeno::Version::Constraint;
#
subtest 'Xeno::Version::parse' => sub {
    my $v = Xeno::Version->parse('1.2.3');
    isa_ok $v, 'Xeno::Version';
    is $v->raw,            '1.2.3',                             'raw preserved';
    is "$v",               '1.2.3',                             'stringification overload returns raw';
    is [ $v->core ],       [ [ 1, '' ], [ 2, '' ], [ 3, '' ] ], 'core segments parsed';
    is [ $v->prerelease ], [],                                  'no prerelease tokens';
    is $v->is_prerelease,  F(),                                 'not a prerelease';

    # Idempotency
    is refaddr( Xeno::Version->parse($v) ), refaddr($v), 'parse returns existing Xeno::Version unchanged';

    # Leading v/V, whitespace, and build metadata
    my $v2 = Xeno::Version->parse('  v2.10.0+build.42  ');
    is $v2->raw,      '  v2.10.0+build.42  ',               'raw preserves original untrimmed string';
    is [ $v2->core ], [ [ 2, '' ], [ 10, '' ], [ 0, '' ] ], 'leading v and +metadata stripped from core';
    my $v3 = Xeno::Version->parse('V3.0');
    is [ $v3->core ], [ [ 3, '' ], [ 0, '' ] ], 'uppercase V stripped';

    # Alphanumeric core segments (e.g., OpenSSL-style)
    my $openssl = Xeno::Version->parse('1.0.2K');
    is [ $openssl->core ], [ [ 1, '' ], [ 0, '' ], [ 2, 'k' ] ], 'alphanumeric core suffix lowercased';

    # Prerelease tokenization
    my $pre1 = Xeno::Version->parse('1.0.0-alpha.12');
    is $pre1->is_prerelease,  T(),             'prerelease detected';
    is [ $pre1->prerelease ], [ 'alpha', 12 ], 'dot-separated prerelease tokens';
    my $pre2 = Xeno::Version->parse('2.0.0-RC1_build');
    is [ $pre2->prerelease ], [ 'rc', 1, '_', 'build' ], 'mixed alphanumeric/punctuation prerelease tokens';

    # Error cases
    like dies { Xeno::Version->parse(undef) },    qr[non-empty string],    'undef rejected';
    like dies { Xeno::Version->parse('   ') },    qr[non-empty string],    'whitespace rejected';
    like dies { Xeno::Version->parse('-alpha') }, qr[Invalid version],     'missing core rejected';
    like dies { Xeno::Version->parse('1.2.') },   qr[Invalid version seg], 'trailing dot rejected';
    like dies { Xeno::Version->parse('1.foo') },  qr[Invalid version seg], 'non-numeric segment rejected';
};
subtest 'Xeno::Version::normalize_distro' => sub {
    is Xeno::Version->normalize_distro(undef),                      undef,         'undef returns undef';
    is Xeno::Version->normalize_distro('   '),                      undef,         'whitespace returns undef';
    is Xeno::Version->normalize_distro(' 1:2.3.4+dfsg1-2ubuntu1 '), '2.3.4',       'strips epoch, +dfsg, and ubuntu suffix';
    is Xeno::Version->normalize_distro('2:1.2.3+ds-4deb12u1'),      '1.2.3',       'strips epoch, +ds, and deb suffix';
    is Xeno::Version->normalize_distro('5.1.0+repack2-10el9'),      '5.1.0',       'strips +repack and el suffix';
    is Xeno::Version->normalize_distro('3.4.0-1fc40'),              '3.4.0',       'strips fc suffix';
    is Xeno::Version->normalize_distro('1.2.3-rc1'),                '1.2.3-rc1',   'preserves -rc prerelease';
    is Xeno::Version->normalize_distro('1.2.3-alpha'),              '1.2.3-alpha', 'preserves -alpha prerelease';
    is Xeno::Version->normalize_distro('1.2.3-beta'),               '1.2.3-beta',  'preserves -beta prerelease';
    is Xeno::Version->normalize_distro('1.2.3-pre'),                '1.2.3-pre',   'preserves -pre prerelease';
    is Xeno::Version->normalize_distro('1.2.3-dev'),                '1.2.3-dev',   'preserves -dev prerelease';
};
subtest 'Xeno::Version::compare and overloaded operators' => sub {

    # Core padding & equality
    is Xeno::Version::compare( '1.2',      '1.2.0' ),   0, 'missing trailing core zeros are equal';
    is Xeno::Version::compare( 'v1.2.0+a', '1.2.0+b' ), 0, 'build metadata ignored in comparison';

    # Alphanumeric core suffixes
    is Xeno::Version::compare( '1.0.2',  '1.0.2a' ), -1, 'numeric core < suffixed core';
    is Xeno::Version::compare( '1.0.2a', '1.0.2k' ), -1, 'alphanumeric core compared lexically';

    # Prerelease ordering (SemVer rules)
    is Xeno::Version::compare( '1.0.0-alpha',   '1.0.0' ),            -1, 'prerelease < release';
    is Xeno::Version::compare( '1.0.0',         '1.0.0-alpha' ),       1, 'release > prerelease';
    is Xeno::Version::compare( '1.0.0-1',       '1.0.0-alpha' ),      -1, 'numeric prerelease < alphanumeric prerelease';
    is Xeno::Version::compare( '1.0.0-alpha',   '1.0.0-alpha.1' ),    -1, 'fewer prerelease fields < more fields';
    is Xeno::Version::compare( '1.0.0-alpha.1', '1.0.0-alpha.beta' ), -1, 'numeric < alpha at same prerelease index';
    is Xeno::Version::compare( '1.0.0-beta',    '1.0.0-rc.1' ),       -1, 'lexical prerelease comparison';

    # Overloaded <=> and cmp (both operand orders for $swap)
    my $v1 = Xeno::Version->parse('1.2.0');
    my $v2 = Xeno::Version->parse('1.10.0');
    ok $v1 < $v2,       'numeric < works (1.2.0 < 1.10.0)';
    ok $v2 > $v1,       'numeric > works';
    ok $v1 == '1.2',    '== against string works';
    ok '1.2' == $v1,    'swapped == against string works';
    ok '1.1.0' < $v1,   'swapped < against string works';
    ok $v1 lt '1.10.0', 'cmp / lt overload uses version comparison, not ASCII';
    ok '1.10.0' gt $v1, 'swapped gt overload uses version comparison';
};
subtest 'Xeno::Version::Constraint::parse & satisfies' => sub {

    # Exact and bare versions
    my $exact = Xeno::Version::Constraint->parse('1.2.3');
    is "$exact",                    '1.2.3', 'stringifies to raw';
    is $exact->is_ref,              F(),     'not a git ref';
    is $exact->satisfies('1.2.3'),  T(),     'exact matches 1.2.3';
    is $exact->satisfies('v1.2.3'), T(),     'exact matches v1.2.3';
    is $exact->satisfies('1.2.4'),  F(),     'exact rejects 1.2.4';

    # Comparators
    my $range = Xeno::Version::Constraint->parse('>= 1.2.0, < 2.0.0, != 1.5.0');
    is $range->satisfies('1.2.0'), T(), 'inclusive lower bound';
    is $range->satisfies('1.9.9'), T(), 'inside range';
    is $range->satisfies('1.5.0'), F(), 'excluded by !=';
    is $range->satisfies('2.0.0'), F(), 'exclusive upper bound';
    is $range->satisfies('1.1.9'), F(), 'below lower bound';

    # Space-separated terms without commas
    my $spaced = Xeno::Version::Constraint->parse('>=1.0.0 <=1.2.0');
    is $spaced->satisfies('1.0.0'), T(), 'space-separated lower';
    is $spaced->satisfies('1.2.0'), T(), 'space-separated upper';
    is $spaced->satisfies('1.2.1'), F(), 'space-separated outside';

    # Global wildcards
    for my $expr ( '*', 'x', 'X', 'latest', 'LATEST' ) {
        my $w = Xeno::Version::Constraint->parse($expr);
        is $w->satisfies('0.0.1'),         T(), "$expr matches 0.0.1";
        is $w->satisfies('99.0.0'),        T(), "$expr matches 99.0.0";
        is $w->satisfies('1.0.0-alpha.1'), F(), "$expr excludes prereleases by default";
    }

    # Partial wildcards
    my $pw = Xeno::Version::Constraint->parse('1.2.x');
    is $pw->satisfies('1.2.0'),  T(), '1.2.x matches 1.2.0';
    is $pw->satisfies('1.2.99'), T(), '1.2.x matches 1.2.99';
    is $pw->satisfies('1.3.0'),  F(), '1.2.x rejects 1.3.0';
    is $pw->satisfies('1.1.9'),  F(), '1.2.x rejects 1.1.9';
    my $pw2 = Xeno::Version::Constraint->parse('3.*');
    is $pw2->satisfies('3.0.0'),  T(), '3.* matches 3.0.0';
    is $pw2->satisfies('3.99.1'), T(), '3.* matches 3.99.1';
    is $pw2->satisfies('4.0.0'),  F(), '3.* rejects 4.0.0';

    # Caret (^) ranges
    my $c1 = Xeno::Version::Constraint->parse('^1.2.3');
    is $c1->satisfies('1.2.3'), T(), '^1.2.3 matches lower bound';
    is $c1->satisfies('1.9.9'), T(), '^1.2.3 matches 1.9.9';
    is $c1->satisfies('2.0.0'), F(), '^1.2.3 rejects 2.0.0';
    is $c1->satisfies('1.2.2'), F(), '^1.2.3 rejects 1.2.2';
    my $c0 = Xeno::Version::Constraint->parse('^0.2.3');
    is $c0->satisfies('0.2.9'), T(), '^0.2.3 matches 0.2.9';
    is $c0->satisfies('0.3.0'), F(), '^0.2.3 rejects 0.3.0';
    my $c00 = Xeno::Version::Constraint->parse('^0.0.3');
    is $c00->satisfies('0.0.3'), T(), '^0.0.3 matches 0.0.3';
    is $c00->satisfies('0.0.4'), F(), '^0.0.3 rejects 0.0.4';
    my $c000 = Xeno::Version::Constraint->parse('^0.0.0');
    is $c000->satisfies('0.0.0'), T(), '^0.0.0 matches 0.0.0';
    is $c000->satisfies('0.0.1'), F(), '^0.0.0 rejects 0.0.1';

    # Tilde (~) ranges
    my $t1 = Xeno::Version::Constraint->parse('~1.2.3');
    is $t1->satisfies('1.2.3'), T(), '~1.2.3 matches 1.2.3';
    is $t1->satisfies('1.2.9'), T(), '~1.2.3 matches 1.2.9';
    is $t1->satisfies('1.3.0'), F(), '~1.2.3 rejects 1.3.0';
    my $t2 = Xeno::Version::Constraint->parse('~1.2');
    is $t2->satisfies('1.2.5'), T(), '~1.2 matches 1.2.5';
    is $t2->satisfies('1.3.0'), F(), '~1.2 rejects 1.3.0';
    my $t3 = Xeno::Version::Constraint->parse('~1');
    is $t3->satisfies('1.5.0'), T(), '~1 matches 1.5.0';
    is $t3->satisfies('2.0.0'), F(), '~1 rejects 2.0.0';

    # OR (||) branches
    my $or = Xeno::Version::Constraint->parse('^1.2.0 || ^3.0.0');
    is scalar( $or->branches ), 2,   'two OR branches parsed';
    is $or->satisfies('1.5.0'), T(), 'matches first branch';
    is $or->satisfies('3.4.0'), T(), 'matches second branch';
    is $or->satisfies('2.0.0'), F(), 'rejects gap between branches';

    # Prerelease handling
    my $no_pre = Xeno::Version::Constraint->parse('>=1.0.0');
    is $no_pre->satisfies('1.2.0-beta.1'), F(), 'prerelease skipped unless branch allows prereleases';
    my $yes_pre = Xeno::Version::Constraint->parse('>=1.0.0-alpha.1');
    is $yes_pre->satisfies('1.0.0-alpha.2'), T(), 'prerelease allowed when branch includes prerelease';
    is $yes_pre->satisfies('1.0.0'),         T(), 'release also matches prerelease-allowing branch';

    # Git refs
    my $ref = Xeno::Version::Constraint->parse('#main');
    ok $ref->is_ref, 'git ref detected';
    is $ref->git_ref,            'main', 'git_ref stripped leading #';
    is $ref->satisfies('main'),  T(),    'matches bare ref name';
    is $ref->satisfies('#main'), T(),    'matches #-prefixed ref name';
    is $ref->satisfies('devel'), F(),    'rejects other ref';

    # Error cases
    like dies { Xeno::Version::Constraint->parse(undef) },     qr[non-empty],       'undef constraint dies';
    like dies { Xeno::Version::Constraint->parse('1.0 || ') }, qr[Empty '\|\|'],    'empty || branch dies';
    like dies { Xeno::Version::Constraint->parse('>=1.0, ') }, qr[Empty ','],       'empty , clause dies';
    like dies { Xeno::Version::Constraint->parse('1.x.2') },   qr[Invalid version], 'mid-version wildcard dies';
    like dies { Xeno::Version::Constraint->parse('==1.0.0') }, qr[Invalid version], 'unsupported == comparator dies';
};
subtest 'Xeno::Version::Constraint::and' => sub {
    my $a = Xeno::Version::Constraint->parse('>=1.0.0, <2.0.0 || >=3.0.0');
    my $b = Xeno::Version::Constraint->parse('>=1.5.0, <3.5.0');
    my $c = $a->and($b);
    isa_ok $c, 'Xeno::Version::Constraint';
    is scalar( $c->branches ), 2, 'Cartesian product of 2x1 branches';
    ok !$c->satisfies('1.2.0'), '1.2.0 rejected';
    ok $c->satisfies('1.5.0'),  '1.5.0 accepted';
    ok !$c->satisfies('2.5.0'), '2.5.0 rejected';
    ok $c->satisfies('3.4.0'),  '3.4.0 accepted';
    ok !$c->satisfies('3.5.0'), '3.5.0 rejected';

    # String argument to ->and
    my $d = $a->and('<1.8.0');
    ok $d->satisfies('1.7.0'),  'and() accepts constraint string';
    ok !$d->satisfies('1.8.0'), 'and() applies string upper bound';

    # Git ref intersections
    my $r1 = Xeno::Version::Constraint->parse('#abc123');
    my $r2 = Xeno::Version::Constraint->parse('#abc123');
    my $r3 = Xeno::Version::Constraint->parse('#def456');
    is $r1->and($r2)->git_ref, 'abc123', 'compatible git refs intersect';
    like dies { $r1->and($r3) }, qr[incompatible git refs], 'different git refs die';
    like dies { $r1->and($a) },  qr[incompatible git refs], 'git ref and semver die';
};
subtest 'Xeno::Version::Constraint::select_best' => sub {
    my $c          = Xeno::Version::Constraint->parse('^3.2.0');
    my @candidates = ( '2.9.0', '3.2.0', '3.4.20', '3.5.0-rc1', '4.0.0', Xeno::Version->parse('3.4.2') );
    my $best       = $c->select_best(@candidates);
    isa_ok $best, 'Xeno::Version';
    is "$best",                             '3.4.20', 'selects highest valid release and skips prerelease/4.0.0';
    is $c->select_best( '1.0.0', '4.0.0' ), undef,    'returns undef when nothing matches';
};
subtest 'SemVer, non-SemVer & distro normalization' => sub {
    my $v1 = Xeno::Version->parse('v1.2.3');
    my $v2 = Xeno::Version->parse('1.2.4-beta.1');
    my $v3 = Xeno::Version->parse('1.2.3+build99');
    ok( $v1 == $v3,                                                           'build metadata ignored in comparison' );
    ok( $v1 < $v2,                                                            '1.2.3 < 1.2.4-beta.1' );
    ok( Xeno::Version->parse('1.2.4-beta.1') < Xeno::Version->parse('1.2.4'), 'prerelease < release' );
    ok( Xeno::Version->parse('1.1.1k') < Xeno::Version->parse('1.1.1w'),      'OpenSSL letter suffixes compare properly' );
    is( Xeno::Version->normalize_distro('1:1.3.1+dfsg-2ubuntu1'), '1.3.1',     'Debian/Ubuntu epoch+dfsg+rev stripped' );
    is( Xeno::Version->normalize_distro('3.2.1-4.fc40'),          '3.2.1',     'Fedora fc40 RPM release stripped' );
    is( Xeno::Version->normalize_distro('1.3.1-r0'),              '1.3.1',     'Alpine r0 stripped' );
    is( Xeno::Version->normalize_distro('1.2.3-rc1'),             '1.2.3-rc1', 'Prerelease suffix preserved' );
};
subtest 'Constraint comparators, intersections & satisfiability' => sub {
    my $caret = Xeno::Version::Constraint->parse('^0.2.3');
    ok( $caret->satisfies('0.2.3') && $caret->satisfies('0.2.9') && !$caret->satisfies('0.3.0'), '0.x caret bounds' );
    my $tilde = Xeno::Version::Constraint->parse('~1.4.2');
    ok( $tilde->satisfies('1.4.9') && !$tilde->satisfies('1.5.0'), 'tilde patch bounds' );
    my $wild = Xeno::Version::Constraint->parse('1.6.x');
    ok( $wild->satisfies('1.6.44') && !$wild->satisfies('1.7.0'), 'wildcard range' );
    my $or = Xeno::Version::Constraint->parse('>=1.0, <2.0 || ^3.0');
    is( $or->select_best(qw[0.9 1.5 2.5 3.1.0 3.2.0-rc1])->raw, '3.1.0', 'select_best skips prerelease unless opted in' );
    my $a   = Xeno::Version::Constraint->parse('>=1.2');
    my $b   = Xeno::Version::Constraint->parse('^1.3');
    my $ab  = $a->and($b);
    my $aba = $ab->and($a);
    ok( $ab->equals($aba),   'and() is idempotent under canonical_signature' );
    ok( $ab->is_satisfiable, 'compatible intersection is satisfiable' );
    my $empty = Xeno::Version::Constraint->parse('<1.3')->and('>=1.3');
    ok( !$empty->is_satisfiable, 'contradictory intersection detected as unsatisfiable' );
    my $ref = Xeno::Version::Constraint->parse('#main');
    ok( $ref->is_ref && $ref->satisfies('main') && $ref->satisfies('#main'), 'git ref constraint' );
};
#
done_testing;
