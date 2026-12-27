#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 13;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(make_lib_dir run_perlc run_perlc_in temp_dir);

my %files = (
    'Foo.pm'   => "package Foo;\nuse strict;\nuse warnings;\n1;\n",
    '.perlcrc' => "---\ncustom_options:\n  - name: testdb\n    description: 'Point to the test db'\n"
        . "  - name: wordy\n    description: 'A description long enough to wrap onto a second line of the help'\n"
        . "  - name: db\n    description: 'Check against this database'\n    value_token: DATABASE\n"
        . "    default_cli:\n      plugin:\n        - My::Setup=DATABASE\n",
);

subtest 'each spelling prints the help' => sub {
    my @flags = qw(--help -? -h --usage);

    plan scalar @flags;

    my $lib_dir = make_lib_dir( \%files );

    for my $flag (@flags) {
        subtest $flag => sub {
            plan 3;

            my $result = run_perlc( '--lib', $lib_dir, $flag );
            is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
            like( $result->{stdout}, qr/\AUsage: perlc \[options\]/,       'prints perlc\'s usage' );
            like( $result->{stdout}, qr/^ {4}-i, --ignore <name>\s+Skip/m, 'summarises the options, short flag first' );
        };
    }
};

subtest 'lists only -? and --help of its spellings' => sub {
    plan 4;

    my $lib_dir = make_lib_dir( \%files );

    for my $command ( ['perlc'], [qw(perlc config)] ) {
        my ( undef, @words ) = @$command;
        my $result = run_perlc( @words, '--lib', $lib_dir, '--help' );
        like( $result->{stdout}, qr/^ {4}-\?, --help\s+Print this summary/m, "@$command --help lists -? and --help" );
        unlike( $result->{stdout}, qr/(?<![\w-])(?:-h|--usage)\b/, 'but neither -h nor --usage' );
    }
};

subtest 'names --man once' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%files );

    for my $command ( ['perlc'], [qw(perlc config)] ) {
        my ( undef, @words ) = @$command;
        my $result            = run_perlc( @words, '--lib', $lib_dir, '--help' );
        my $man_mention_count = () = $result->{stdout} =~ /--man\b/g;
        is( $man_mention_count, 1, "@$command --help" );
    }
};

subtest 'lists the custom options saved in the .perlcrc' => sub {
    plan 4;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--help' );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/^Custom options saved in \Q$lib_dir\E\/\.perlcrc:\n/m, 'under a heading naming the .perlcrc' );
    like( $result->{stdout}, qr/^\s+--testdb\s+Point to the test db\n/m,               'with its description' );
    like( $result->{stdout}, qr/^\s+--db=DATABASE\s+Check against this database\n/m,   'and any value it takes' );
};

subtest 'perlc config has its own help' => sub {
    plan 9;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( qw(config --help --lib), $lib_dir );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like(
        $result->{stdout},
        qr/\AUsage: perlc config add \[<name>\[=<TOKEN>\]\] \[--description <text>\]/,
        'with the config usage'
    );
    like( $result->{stdout}, qr/^--description\.  With =<TOKEN>, the custom option takes a value/m, 'explaining a value token' );
    like( $result->{stdout}, qr/^Options for perlc config:\n\n\s+--description <text>\s+The description/m, 'its own options' );
    like( $result->{stdout}, qr/^Options to save or delete:\n\n\s+--env-override-json/m, 'the options it saves' );
    unlike( $result->{stdout}, qr/--verbose/, 'without those it cannot save' );
    like( $result->{stdout}, qr/^\s+--testdb\s+Point to the test db\n/m, 'and the custom options saved' );

    $result = run_perlc( '--lib', $lib_dir, '--help' );
    unlike( $result->{stdout}, qr/--description/, 'which the compile check help leaves out' );
    like( $result->{stdout}, qr/^Options for perlc:\n/m, 'under a heading naming perlc' );
};

subtest 'says what perlc does' => sub {
    plan 1;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--help' );
    like( $result->{stdout}, qr/\]\n\nCompile check a whole Perl repository/, 'after the usage' );
};

subtest 'names what each option takes' => sub {
    plan 3;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--help' );
    like( $result->{stdout}, qr/^\s+--lib <directory>\s+Found/m,          'such as a directory' );
    like( $result->{stdout}, qr/^\s+--plugin <module\[=config\]>\s+Add/m, 'or a module, with its configuration' );
    unlike( $result->{stdout}, qr/<value>/, 'never a bare value' );
};

subtest 'wraps the descriptions to an 80-column terminal' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--help' );

    my @too_wide_option_lines = grep { /^ {4}/ && length > 79 } split /\n/, $result->{stdout};
    is( \@too_wide_option_lines, [], 'no option line is wider than 79 columns' );

    my ( $first_line_up_to_description, $continuation_indent ) = $result->{stdout} =~ /^(\s+--wordy\s+)A description.*\n(\s+)\S/m;
    is( length $continuation_indent, length $first_line_up_to_description, 'continuing under the description' );
};

subtest 'wins over an unknown option' => sub {
    plan 3;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--no-such-option', '--help' );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/\AUsage: perlc \[options\]/, 'prints the usage' );
    unlike( $result->{stderr}, qr/Unknown argument/, 'without rejecting the unknown option' );
};

subtest 'an abbreviation prints the help' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--hel' );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/\AUsage: perlc \[options\]/, 'prints perlc\'s usage' );
};

subtest 'wins over an invalid .perlcrc' => sub {
    plan 4;

    my $lib_dir = make_lib_dir( { 'Foo.pm' => $files{'Foo.pm'}, '.perlcrc' => "---\ncustom_options: 3\n" } );
    my $result  = run_perlc( '--lib', $lib_dir, '--help' );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/\AUsage: perlc \[options\]/, 'prints the usage' );
    my ($why_not_listed) = $result->{stdout} =~ /\n\nCustom options not listed: (.+)\z/s;
    like(
        $why_not_listed,
        qr/\A\Q$lib_dir\E\/\.perlcrc must have custom_options/,
        'ending with why the custom options are not listed'
    );
    is( $result->{stderr}, '', 'without the usage error' );
};

subtest 'wins over an empty option value' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--ignore', '', '--help' );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/^\s+--testdb\s+Point to the test db\n/m, 'and lists the custom options' );
};

subtest 'wins over an error finding the lib directory' => sub {
    plan 4;

    my $dir = temp_dir('two_repos');
    # Two lib dirs in cwd, so neither can be chosen
    for my $repo_name (qw(one two)) {
        $dir->child("$repo_name/.perlcrc")->touchpath;
    }

    my $result = run_perlc_in( $dir, '--help' );
    is( $result->{exit}, 0, 'exits 0' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/\AUsage: perlc \[options\]/, 'prints the usage' );
    my ($why_not_listed) = $result->{stdout} =~ /\n\nCustom options not listed: (.+)\z/s;
    like( $why_not_listed, qr/\AFound several lib directories/, 'ending with why the custom options are not listed' );
    is( $result->{stderr}, '', 'without the usage error' );
};
