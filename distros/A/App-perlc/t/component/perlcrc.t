#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 7;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Perlcrc;
use App::perlc::UsageError;

use Local::PerlcTest qw(temp_dir);

# Each .perlcrc loaded from its own dir, so several load side by side

subtest 'two loaded side by side' => sub {
    plan 4;

    my $one = make_dir("default_cli:\n  ignore:\n    - 'One::'\n");
    my $two = make_dir("default_cli:\n  ignore:\n    - 'Two::'\n");

    my $perlcrc_one = App::perlc::Perlcrc->new( dir => $one )->load;
    my $perlcrc_two = App::perlc::Perlcrc->new( dir => $two )->load;

    is( $perlcrc_one->default_cli->TO_HASH, { ignore => ['One::'] },            'the first has its own defaults' );
    is( $perlcrc_two->default_cli->TO_HASH, { ignore => ['Two::'] },            'and the second its own' );
    is( $perlcrc_one->path->stringify,      $one->child('.perlcrc')->stringify, 'the first is at its own path' );
    is( $perlcrc_two->path->stringify,      $two->child('.perlcrc')->stringify, 'and the second at its own' );
};

subtest 'created for a directory, then loaded' => sub {
    plan 3;

    my $dir = make_dir("default_cli:\n  ignore:\n    - 'Saved::'\n");

    my $perlcrc = App::perlc::Perlcrc->new( dir => $dir );

    is( $perlcrc->path->stringify, $dir->child('.perlcrc')->stringify, "is at its directory's path before loading" );
    is( $perlcrc->TO_HASH,         {},                                 'and holds nothing saved until loaded' );

    $perlcrc->load;

    is( $perlcrc->default_cli->TO_HASH, { ignore => ['Saved::'] }, 'loading fills in what the file saves' );
};

subtest 'a directory without a .perlcrc' => sub {
    plan 2;

    my $dir = temp_dir('none');

    my $perlcrc = App::perlc::Perlcrc->new( dir => $dir )->load;

    is( $perlcrc->TO_HASH, {}, 'loads with nothing saved' );
    ok( !$perlcrc->path->exists, 'and loading creates no file' );
};

subtest 'save' => sub {
    plan 2;

    my $empty = temp_dir('empty');
    my $other = make_dir("default_cli:\n  ignore:\n    - 'Other::'\n");

    App::perlc::Perlcrc->new( dir => $empty )->load->save;

    is( $empty->child('.perlcrc')->slurp_utf8, App::perlc::Perlcrc->HEADER, 'writes to the directory it was loaded from' );
    my $other_perlcrc = App::perlc::Perlcrc->new( dir => $other )->load;

    is( $other_perlcrc->default_cli->TO_HASH, { ignore => ['Other::'] }, 'and not to another' );
};

subtest 'a badly formed .perlcrc dies with the message, rather than exiting' => sub {
    my @cases = (
        {   name     => 'not a yaml hash',
            content  => "- 1\n",
            expected => 'must be a yaml hash',
        },
        {   name     => 'an unknown field',
            content  => "surprise: {}\n",
            expected => 'has unknown fields: surprise',
        },
        {   name     => 'namespaces that are not package names',
            content  => "namespaces:\n  - 'Foo::'\n",
            expected => 'must have namespaces as a list of package names',
        },
        {   name     => 'an option that cannot be saved',
            content  => "default_cli:\n  verbose: 1\n",
            expected => 'has default_cli verbose, which cannot be saved',
        },
        {   name     => 'custom options saved as a hash keyed by name, as before',
            content  => "custom_options:\n  testdb:\n    description: d\n",
            expected => 'must have custom_options as a yaml list, each custom option with its name',
        },
        {   name     => 'a custom option name that is not valid',
            content  => "custom_options:\n  - name: 'bad name'\n    description: d\n",
            expected => 'has custom_options bad name, which may only contain letters, numbers, underscores, '
                . 'and dashes, and must not start with a dash or underscore',
        },
        {   name     => 'a custom option that is not a yaml hash',
            content  => "custom_options:\n  - x\n",
            expected => 'must have each of custom_options as a yaml hash',
        },
        {   name     => 'a custom option without a name',
            content  => "custom_options:\n  - description: d\n",
            expected => 'must have each of custom_options with a name as a string',
        },
        {   name     => 'a custom option name saved twice',
            content  => "custom_options:\n  - name: testdb\n    description: d\n  - name: testdb\n    description: e\n",
            expected => 'has custom_options testdb more than once',
        },
        {   name     => 'a value token that is not all caps',
            content  => "custom_options:\n  - name: db\n    description: d\n    value_token: db\n",
            expected => 'has custom_options db value_token db, which must be an all-caps word, such as VALUE',
        },
        {   name     => 'a value token that is not a string',
            content  => "custom_options:\n  - name: db\n    description: d\n    value_token:\n      - A\n",
            expected => 'must have custom_options db value_token as a string',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $name     = delete $case->{name}     // confess 'name is required';
        my $content  = delete $case->{content}  // confess 'content is required';
        my $expected = delete $case->{expected} // confess 'expected is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $dir = make_dir($content);

        is( dies { App::perlc::Perlcrc->new( dir => $dir )->load }, "@{[ $dir->child('.perlcrc') ]} $expected", $name );
    }
};

# Usage errors are App::perlc::UsageError, so callers catch only those
subtest 'a badly formed .perlcrc throws App::perlc::UsageError' => sub {
    plan 2;

    my $dir = make_dir("- 1\n");

    my $error = dies { App::perlc::Perlcrc->new( dir => $dir )->load };

    isa_ok( $error, ['App::perlc::UsageError'], 'the error' );
    is( $error->message, "@{[ $dir->child('.perlcrc') ]} must be a yaml hash", 'with the message' );
};

# Not the user's mistake in writing it, so no usage error
subtest 'an unreadable .perlcrc dies with the error reading it' => sub {
    my $dir     = make_dir("namespaces:\n  - Foo\n");
    my $perlcrc = $dir->child('.perlcrc');

    $perlcrc->chmod(0);
    skip_all 'this user can read a file without read permission, as root can' if -r $perlcrc;

    plan 2;

    my $error = dies { App::perlc::Perlcrc->new( dir => $dir )->load };

    isa_ok( $error, ['Path::Tiny::Error'], 'the error' );
    ok( !App::perlc::UsageError->caught($error), 'which is not a usage error' );
};

# New dir whose .perlcrc holds $content
sub make_dir {
    my $content = shift;

    my $dir = temp_dir('perlcrc');

    $dir->child('.perlcrc')->spew_utf8($content);

    return $dir;
}
