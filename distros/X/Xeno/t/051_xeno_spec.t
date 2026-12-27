use v5.40;
use builtin qw[is_bool];
use Test2::V1 -ipP;
no warnings qw[experimental::builtin];
use blib;
use Xeno::Spec;
#
subtest 'parse basic forms' => sub {
    subtest q['zlib'] => sub {
        ok my $s1 = Xeno::Spec->parse('zlib'), 'parsed';
        isa_ok $s1, 'Xeno::Spec';
        is $s1->provider,         undef,  'no provider';
        is $s1->name,             'zlib', 'name parsed';
        is $s1->version,          undef,  'no version';
        is $s1->version_string,   undef,  'version_string undef';
        is $s1->has_provider,     F(),    'has_provider false';
        is $s1->has_version,      F(),    'has_version false';
        is $s1->has_options,      F(),    'has_options false';
        is $s1->has_components,   F(),    'has_components false';
        is [ $s1->components ],   [],     'empty components';
        is $s1->component_string, '',     'empty component_string';
        is "$s1",                 'zlib', 'stringifies cleanly';
    };
    subtest q['  XRepo::libsdl3@^3.4.0  '] => sub {    # Provider case normalization + version constraint
        ok my $s2 = Xeno::Spec->parse('  XRepo::libsdl3@^3.4.0  '), 'parsed';
        ok $s2->has_provider,                                       'has_provider true';
        ok $s2->has_version,                                        'has_version true';
        is $s2->provider, 'xrepo',   'provider lowercased';
        is $s2->name,     'libsdl3', 'name parsed';
        isa_ok $s2->version, 'Xeno::Version::Constraint';
        is $s2->version_string, '^3.4.0',                'version_string preserved';
        is "$s2",               'xrepo::libsdl3@^3.4.0', 'to_string round-trip';
    };
    subtest 'github::libsdl-org/SDL@#release-3.4.20' => sub {    # Git ref version
        ok my $git = Xeno::Spec->parse('github::libsdl-org/SDL@#release-3.4.20'), 'parsed';
        is $git->provider, 'github',         'github provider';
        is $git->name,     'libsdl-org/SDL', 'slash preserved for github provider';
        ok $git->version->is_ref, 'git ref parsed';
        is $git->version->git_ref, 'release-3.4.20', 'git ref name';
        is [ $git->components ],   [],               'no components extracted for github';
    }
};
subtest 'Scoped names, dotted names, and components' => sub {
    subtest '@myorg/my-lib@1.2.3' => sub {                       # npm-style scoped package'
        my $scoped = Xeno::Spec->parse('@myorg/my-lib@1.2.3');
        is $scoped->name,           '@myorg/my-lib', 'scoped name keeps slash';
        is $scoped->version_string, '1.2.3',         'scoped package version parsed';
        is [ $scoped->components ], [],              'no components split from scoped name';
    };
    subtest 'example.com/pkg@2.0.0' => sub {                     # Dotted module path (e.g., Go-style domain prefix)
        my $dotted = Xeno::Spec->parse('example.com/pkg@2.0.0');
        is $dotted->name,           'example.com/pkg', 'dotted prefix keeps slash in name';
        is [ $dotted->components ], [],                'no components split from dotted name';
    };
    {                                                            # Components via slash with comma or '+'
        subtest 'boost/filesystem,system,thread@>=1.80' => sub {
            ok my $c1 = Xeno::Spec->parse('boost/filesystem,system,thread@>=1.80'), 'parsed';
            is $c1->name,           'boost',                              'package name extracted before slash';
            is [ $c1->components ], [ 'filesystem', 'system', 'thread' ], 'comma components parsed';
            ok $c1->has_components, 'has_components true';
            is $c1->component_string, 'filesystem,system,thread', 'component_string joined';
        };
        subtest 'qt6/core+gui+core' => sub {
            ok my $c2 = Xeno::Spec->parse('qt6/core+gui+core'), 'parsed';
            is [ $c2->components ], [ 'core', 'gui' ], '+ components parsed and deduplicated in order';
        }
    };
    subtest 'qt6/core[components="gui,widgets",component=core]' => sub {    # Components via options block merged with slash components
        ok my $c3 = Xeno::Spec->parse('qt6/core[components="gui,widgets",component=core]'), 'parsed';
        is [ $c3->components ], [ 'core', 'gui', 'widgets' ], 'option components merged and deduplicated';
        is $c3->has_options,    F(),                          'components/component keys removed from options hash';
    }
};
subtest 'Option parsing and quoting' => sub {
    subtest q{openssl[+shared,-tests,pic=true,cflags="-O2 -Wall -DFOO=\"bar\"",note='a,b [c]',empty=""]} => sub {
        ok my $spec = Xeno::Spec->parse(q{openssl[+shared,-tests,pic=true,cflags="-O2 -Wall -DFOO=\"bar\"",note='a,b [c]',empty=""]}), 'parsed';
        #
        ok $spec->has_options, 'has_options true';
        #
        my $shared = $spec->option('shared');
        ok is_bool($shared) && $shared, '+shared is boolean true';
        #
        my $tests = $spec->option('tests');
        ok is_bool($tests) && !$tests, '-tests is boolean false';
        #
        is $spec->option('pic'),     'true',                  'unquoted key=val stored as string';
        is $spec->option('cflags'),  '-O2 -Wall -DFOO="bar"', 'double-quoted unescaping works';
        is $spec->option('note'),    'a,b [c]',               'single-quoted preserves commas and brackets';
        is $spec->option('empty'),   '',                      'empty quoted string supported';
        is $spec->option('missing'), U(),                     'missing option returns undef';

        # Defensive copy check on ->options()
        my $copy = $spec->options;
        $copy->{injected} = 'evil';
        is $spec->option('injected'), U(), 'mutating returned options hashref does not mutate spec';
    };
    subtest 'curl[]' => sub {    # Empty option block
        my $empty_opts = Xeno::Spec->parse('curl[]');
        is $empty_opts->has_options, F(), 'empty [] yields no options';
    }
};
subtest 'matches_version' => sub {
    my $any = Xeno::Spec->parse('zlib');
    ok $any->matches_version('0.1.0'),  'unversioned spec matches any version';
    ok $any->matches_version('99.0.0'), 'unversioned spec matches 99.0.0';
    #
    my $pinned = Xeno::Spec->parse('zlib@^1.2.11');
    ok $pinned->matches_version('1.3.1'),  'matches within caret range';
    ok !$pinned->matches_version('2.0.0'), 'rejects outside caret range';
};
subtest 'with_overrides and immutability' => sub {
    my $base = Xeno::Spec->parse('xrepo::openssl/crypto@>=1.1.1[+shared,pic=on]');
    #
    my $over = $base->with_overrides(
        provider   => 'conan',
        version    => '<3.0.0',
        with       => ['debug'],
        without    => ['shared'],
        opts       => { pic => 'off', cxx => 'c++20' },
        components => 'ssl,crypto'
    );

    # Original remains untouched
    is $base->provider,       'xrepo',   'original provider unchanged';
    is $base->version_string, '>=1.1.1', 'original version unchanged';
    ok $base->option('shared'), 'original +shared unchanged';
    is $base->option('pic'),  'on',       'original pic unchanged';
    is [ $base->components ], ['crypto'], 'original components unchanged';

    # Overridden spec reflects all changes
    is $over->provider,                 'conan', 'provider overridden';
    is $over->matches_version('1.1.1'), T(),     'intersected version lower bound kept';
    is $over->matches_version('3.0.0'), F(),     'intersected version upper bound enforced';
    ok is_bool( $over->option('debug') )  && $over->option('debug'),   'with added +debug';
    ok is_bool( $over->option('shared') ) && !$over->option('shared'), 'without flipped shared to false';
    is $over->option('pic'),  'off',               'opts overwrote pic';
    is $over->option('cxx'),  'c++20',             'opts added cxx';
    is [ $over->components ], [ 'ssl', 'crypto' ], 'components replaced from string';

    # Arrayref components override & parse(%overrides) shortcut
    my $via_parse = Xeno::Spec->parse( 'fmt@>=9.0', components => ['core'], with => ['header_only'] );
    is( [ $via_parse->components ], ['core'], 'parse forwards %overrides' );
    ok( $via_parse->option('header_only'), 'parse(%overrides) applies with flags' );
};
subtest 'to_string formatting' => sub {
    ok my $spec = Xeno::Spec->parse('apt::foo/b,a@1.0[z="hello \"world\"",+enabled,-disabled,empty="",alpha=42]'), 'parsed';
    is $spec->to_string, 'apt::foo/b,a@1.0[alpha=42,-disabled,empty="",+enabled,z="hello \\"world\\""]',
        'to_string sorts options, keeps component order, quotes spaces/empty, and formats bools';
    is "$spec", $spec->to_string, '"" overload delegates to to_string';
};
subtest 'Validation and parse error handling' => sub {
    like dies { Xeno::Spec->parse(undef) },          qr[non-empty],              'undef spec dies';
    like dies { Xeno::Spec->parse('  ') },           qr[non-empty],              'blank spec dies';
    like dies { Xeno::Spec->parse('@1.0.0') },       qr[Missing package name],   'missing name dies';
    like dies { Xeno::Spec->parse('[+a]') },         qr[Missing package name],   'options-only spec dies';
    like dies { Xeno::Spec->parse('::pkg') },        qr[Invalid provider],       'empty provider dies';
    like dies { Xeno::Spec->parse('1bad::pkg') },    qr[Invalid provider],       'numeric-start provider dies';
    like dies { Xeno::Spec->parse('pkg@') },         qr[Empty version],          'trailing @ dies';
    like dies { Xeno::Spec->parse('pkg/') },         qr[Invalid package name],   'trailing / dies';
    like dies { Xeno::Spec->parse('pkg]') },         qr[Unexpected '\]'],        'stray ] dies';
    like dies { Xeno::Spec->parse('pkg[+a') },       qr[Unclosed option list],   'unclosed [ dies';
    like dies { Xeno::Spec->parse('pkg[+a]extra') }, qr[Unexpected trailing],    'trailing chars after ] die';
    like dies { Xeno::Spec->parse('pkg[+a,]') },     qr[Trailing comma],         'trailing comma in options dies';
    like dies { Xeno::Spec->parse('pkg[,+a]') },     qr[Empty option entry],     'leading comma in options dies';
    like dies { Xeno::Spec->parse('pkg[bare]') },    qr[Malformed option token], 'bare option token dies';
    like dies { Xeno::Spec->parse('pkg[1bad=1]') },  qr[Invalid option name],    'invalid option key dies';
    like dies { Xeno::Spec->parse('pkg[k=a b]') },   qr[Invalid unquoted],       'unquoted space in value dies';
    like dies { Xeno::Spec->parse('pkg[k=]') },      qr[Invalid unquoted],       'empty unquoted value dies';
};
subtest 'Basic, scoped, component, and bracketed specs' => sub {
    my $s = Xeno::Spec->parse('xrepo::libsdl3/wayland,opengl@^3.2[+wayland,-x11,cxxstd=20,msg="a, b"]');
    is( $s->provider,          'xrepo',              'provider' );
    is( $s->name,              'libsdl3',            'name' );
    is( [ $s->components ],    [qw[wayland opengl]], 'components' );
    is( $s->version_string,    '^3.2',               'version' );
    is( $s->option('wayland'), true,                 '+flag is true' );
    is( $s->option('x11'),     false,                '-flag is false' );
    is( $s->option('cxxstd'),  '20',                 'bare kv' );
    is( $s->option('msg'),     'a, b',               'quoted kv with comma/space' );
    my $scoped = Xeno::Spec->parse('@myorg/my-lib@1.2.3');
    is( $scoped->name,           '@myorg/my-lib', 'scoped package preserves slash' );
    is( [ $scoped->components ], [],              'scoped package does not split components' );
    my $gh = Xeno::Spec->parse('github::Kitware/CMake@^4.0');
    is( $gh->name,           'Kitware/CMake', 'github:: owner/repo kept intact' );
    is( [ $gh->components ], [],              'github:: does not split components' );
    my $plus = Xeno::Spec->parse('gtk+@^3.24[+x11]');
    is( $plus->name, 'gtk+', 'trailing + in package name preserved' );
};
subtest 'Overrides & round-trip' => sub {
    my $s = Xeno::Spec->parse('zlib@>=1.2[+shared]');
    my $o = $s->with_overrides( version => '<1.4', without => ['shared'], opts => { mode => 'debug' } );
    is( $o->option('shared'), false,   'without overrides +shared' );
    is( $o->option('mode'),   'debug', 'opts merged' );
    ok( $o->matches_version('1.3.1') && !$o->matches_version('1.4.0'), 'intersected version range' );
    my $rt = Xeno::Spec->parse( $o->to_string );
    is( $rt->name,             'zlib',  'round-trip name' );
    is( $rt->option('shared'), false,   'round-trip -shared' );
    is( $rt->option('mode'),   'debug', 'round-trip mode' );
};
#
done_testing;
