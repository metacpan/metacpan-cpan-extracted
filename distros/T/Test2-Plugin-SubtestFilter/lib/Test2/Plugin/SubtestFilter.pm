package Test2::Plugin::SubtestFilter;
use 5.024;
use strict;
use warnings;
use Encode qw(decode_utf8);
use Test2::API qw(context);

our $VERSION = "v0.71.0";

our $SEPARATOR = ' ';

use constant DEBUG => $ENV{SUBTEST_FILTER_DEBUG} ? 1 : 0;

sub import {
    my $class = shift;
    my ($caller, $file_path) = caller;

    $file_path = _guess_file_path($file_path);

    $class->apply_plugin($caller, $file_path);
}

# If file_path is an eval (e.g., "(eval 19)"), find the real file
# by checking caller stack. This happens when:
#   - Import::Into: uses eval with #line directive, so caller(2) finds real file
#   - String eval without #line: caller(1-3) are all "(eval N)", caller(4) finds real file
# If real file not found within 4 levels, die with instructions to use apply_plugin().
sub _guess_file_path {
    my ($file_path) = @_;

    return $file_path unless $file_path =~ /^\(eval \d+\)$/;

    for my $level (1 .. 4) {
        my @info = caller($level) or last;
        return $info[1] if $info[1] !~ /^\(eval \d+\)$/;
    }

    die "Cannot determine file path from eval context. "
      . "Please use apply_plugin() directly: "
      . "Test2::Plugin::SubtestFilter->apply_plugin(__PACKAGE__, __FILE__)";
}

sub apply_plugin {
    my ($class, $target_package, $target_file) = @_;

    unless (length $ENV{SUBTEST_FILTER}) {
        # No filter set, do nothing
        return undef;
    }

    # Get original subtest function from caller's namespace
    # If it doesn't exist, do nothing
    my $orig = $target_package->can('subtest') or return;

    # Parse subtest structure from file
    my $all_subtests = _parse_subtest_structure($target_file);

    # Override subtest in caller's namespace
    no strict 'refs';
    no warnings 'redefine';
    *{"${target_package}::subtest"} = _create_filtered_subtest($orig, $all_subtests);

    return 1;
}

# Get subtest filter regex from environment variable
sub _get_subtest_filter_regex {
    my $subtest_filter = $ENV{SUBTEST_FILTER};
    return undef unless length $subtest_filter;

    # Decode UTF-8 if necessary
    if ($subtest_filter =~ /[\x80-\xFF]/) {
        $subtest_filter = decode_utf8($subtest_filter);
    }

    my $regexp = eval { qr/$subtest_filter/ };
    die "SUBTEST_FILTER ($regexp) is not a valid regexp: $@" if $@;

    return $regexp;
}

# Parse subtest structure from file
sub _parse_subtest_structure {
    my ($file_path) = @_;

    # Read file content
    open my $fh, '<:encoding(UTF-8)', $file_path
        or die "Cannot open $file_path: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    # Scan common test syntax, not arbitrary Perl. We do NOT support:
    #   - Coderef variables, computed or interpolated names, or escaped names
    #   - Complex quote-like operators (e.g. q{} or qr with unbalanced
    #     braces, nested delimiters or embedded Perl)
    #   - Other regexp delimiters, or a bare /.../ over several lines
    #
    # Supported patterns:
    # 1. subtest 'name' => sub { }    - quoted with fat comma
    # 2. subtest "name" => sub { }    - double quoted with fat comma
    # 3. subtest('name' => sub { })   - parenthesized with quoted name and fat comma
    # 4. subtest('name', sub { })     - parenthesized with quoted name and comma
    # 5. subtest name => sub { }      - bareword (ASCII/Unicode) with fat comma
    # 6. subtest(name => sub { })     - parenthesized with bareword and fat comma

    my $gap = qr/(?:\s|\#[^\n]*)*+/;
    # All name alternatives share capture 1. Capture 2 is an ordinary brace.
    my $declaration = qr{
        \bsubtest\b $gap (?: \( $gap )?
        (?| '(?<name>[^']+)' | "(?<name>[^"]+)" | (?<name>\w+) )
        $gap (?:=>|,) $gap (?:\\?&)? sub $gap \{
    }x;

    # Consume literals before looking for comments, braces or declarations.
    # Recognize heredocs, qw lists and simple slash, hash or brace delimiters. A bare /.../
    # is a regexp only on one line and where a term is expected: elsewhere / divides.
    my $bare  = qr{/(?:\\.|[^/\\\n])*/};
    my $slash = qr{(?:\\.|[^/\\])*};
    my $hash  = qr{(?:\\.|[^\#\\])*};
    my $braced = qr{\{(?:\\.|[^{}\\])*\}};
    my $skip = qr{
          ^=[a-zA-Z] .*? (?: ^=cut\b [^\n]* | \z )
        | '(?:\\.|[^'\\])*' | "(?:\\.|[^"\\])*"
        | \$ [\#"'`]
        | << (?<indented>~?) (?| \h* "(?<tag>[^"\n]+)" | \h* '(?<tag>[^'\n]+)' | (?<tag>[A-Za-z_]\w*) )
            [^\n\{\}]* \n .*? ^ (?(?{ $+{indented} }) \h* ) \k<tag> $
        | (?<![\$\@\%]) \bqw \s* (?: \([^)]*\) | \[[^\]]*\] | \{[^\{\}]*\} | /[^/]*/ | <[^>]*> | \#[^\#]*\# | \|[^|]*\| )
        | (?<![\$\@\%]) \b s (?: \h* (?=[/\{]) )?+ (?: /$slash/$slash/ | \#$hash\#$hash\# | $braced $braced )
        | (?<![\$\@\%]) \b (?:m|qr|q|qq) (?: \h* (?=[/\{]) )?+ (?: /$slash/ | \#$hash\# | $braced )
        | (?: =~ | !~ | [(,!] | && | \|\| | \b(?:split|grep|if|unless|and|or|not|return)\b ) \h* $bare
        | \# [^\n]*
    }xms;

    # Each open brace remembers its subtest path. Ordinary blocks inherit
    # the enclosing path, so every declaration is visited exactly once.
    my @blocks = ([]);
    my @paths;
    while ($content =~ /$skip|$declaration|(?<brace>[{}])/g) {
        if (defined $+{brace}) {
            if ($+{brace} eq '{') {
                push @blocks, $blocks[-1];
            } else {
                pop @blocks if @blocks > 1;
            }
        } elsif (defined $+{name}) {
            my $path = [@{$blocks[-1]}, $+{name}];
            push @paths, $path;
            push @blocks, $path;
        }
    }
    return \@paths;
}

sub _matches_subtest {
    my ($path, $paths, $filter) = @_;

    # A direct match at any level selects the entire branch.
    for my $i (0 .. $#$path) {
        return 1 if join($SEPARATOR, @$path[0 .. $i]) =~ $filter;
    }

    # Only enter an unmatched branch to reach a matching descendant.
    DESCENDANT: for my $candidate (@$paths) {
        next unless @$candidate > @$path;
        for my $i (0 .. $#$path) {
            next DESCENDANT if $candidate->[$i] ne $path->[$i];
        }
        return 1 if join($SEPARATOR, @$candidate) =~ $filter;
    }
    return 0;
}

# Create a filtered subtest wrapper
sub _create_filtered_subtest {
    my ($original_subtest, $target_all_subtests) = @_;

    return sub {
        my $filter = _get_subtest_filter_regex();

        # If no filter is set, run the original subtest
        unless ($filter) {
            goto &$original_subtest;
        }

        my $name = shift;
        my $params = ref($_[0]) eq 'HASH' ? shift(@_) : {};
        my $code = shift;
        my @args = @_;

        my $ctx = context();
        my $hub = $ctx->hub;

        $hub->set_meta(subtest_name => $name);

        # Collect subtest names from the hub stack, skipping hubs without
        # metadata (e.g., created by run_subtest / subtest_streamed which
        # bypass the overridden subtest).
        my @stacked_subtest_names = grep { defined } map { $_->get_meta('subtest_name') } $ctx->stack->all;
        my $has_unknown_hub = @stacked_subtest_names != $ctx->stack->all;

        # With unknown hubs the runtime path may not align with the source.
        if ($has_unknown_hub || _matches_subtest(\@stacked_subtest_names, $target_all_subtests, $filter)) {
            my $pass = $original_subtest->($name, $params, $code, @args);
            $ctx->release;
            return $pass;
        }

        # No match found, skip the subtest
        if (DEBUG) {
            $ctx->skip($name);
        }
        $ctx->release;
        return 1;
    }
}

1;
__END__

=encoding utf-8

=head1 NAME

Test2::Plugin::SubtestFilter - Filter subtests by name

=head1 SYNOPSIS

    # t/test.t
    use Test2::V0;
    use Test2::Plugin::SubtestFilter;

    subtest 'foo' => sub {
        ok 1;
        subtest 'bar' => sub { ok 1 };
    };

    subtest 'baz' => sub {
        ok 1;
    };

    done_testing;

Then run with filtering:

    # Run only 'foo' subtest and all its children
    $ SUBTEST_FILTER=foo prove -lv t/test.t

    # Run nested 'bar' subtest (and its parent 'foo')
    $ SUBTEST_FILTER=bar prove -lv t/test.t

    # Use regex patterns
    $ SUBTEST_FILTER='ba' prove -lv t/test.t  # Matches 'bar' and 'baz'

    # Run all tests (no filtering)
    $ prove -lv t/test.t

=head1 DESCRIPTION

Test2::Plugin::SubtestFilter is a Test2 plugin that allows you to selectively run
specific subtests based on environment variables. This is useful when you want to
run only a subset of your tests during development or debugging.

=head1 FILTERING BEHAVIOR

The plugin matches subtest names using partial matching (substring or regex pattern).
For nested subtests, the full name is constructed by joining parent and child names
with spaces.

=head2 How Matching Works

=over 4

=item * B<Simple match>

    subtest 'foo' => sub { ... };
    # SUBTEST_FILTER=foo matches 'foo'
    # SUBTEST_FILTER=fo  matches 'foo' (partial match)

=item * B<Nested subtest match>

    subtest 'parent' => sub {
        subtest 'child' => sub { ... };
    };
    # Full name is: 'parent child'
    # SUBTEST_FILTER=child         matches 'parent child'
    # SUBTEST_FILTER='parent child' matches 'parent child'

=item * B<When parent matches>

When a parent subtest matches the filter, ALL its children are executed.

    SUBTEST_FILTER=parent prove -lv t/test.t
    # Executes 'parent' and all nested subtests inside it

=item * B<When child matches>

When a nested child matches the filter, its parent is executed but only the
matching children run. Non-matching siblings are skipped.

    SUBTEST_FILTER=child prove -lv t/test.t
    # Executes 'parent' (to reach 'child') but skips other children

=item * B<No match>

Subtests that don't match the filter are skipped.

=item * B<No filter set>

When C<SUBTEST_FILTER> is not set, all tests run normally.

=back

=head1 METHODS

=head2 apply_plugin

    Test2::Plugin::SubtestFilter->apply_plugin($target_package, $target_file);

Applies the subtest filtering functionality to the specified package.
Normally called automatically via C<import()>. For advanced users only.

=head1 ENVIRONMENT VARIABLES

=over 4

=item * C<SUBTEST_FILTER>

Regular expression pattern for partial matching against subtest names.
Supports both substring matching and full regex patterns.

    SUBTEST_FILTER=foo      # Matches 'foo', 'foobar', 'my foo test', etc.
    SUBTEST_FILTER='foo.*'  # Matches 'foo', 'foobar', 'foo_test', etc.
    SUBTEST_FILTER='foo|bar' # Matches 'foo' or 'bar'

=back

=head1 CAVEATS

=over 4

=item * This plugin must be loaded AFTER Test2::V0 or Test2::Tools::Subtest,
as it needs to override the C<subtest> function that they export.

=item * The plugin modifies the C<subtest> function in the caller's namespace,
which may interact unexpectedly with other code that also modifies C<subtest>.

=back

=head1 LIMITATIONS

The plugin scans source with regular expressions to find nested subtests.
It skips comments, POD, quoted strings, heredocs, C<qw> lists and simple
slash, hash or brace delimited patterns. It cannot reliably handle computed
or escaped names, coderef variables, a bare C</.../> in an unusual place or
over several lines, or complex quoting such as C<q{}> or C<qr> with
unbalanced braces or nested delimiters.

=head1 SEE ALSO

=over 4

=item * L<Test2::V0> - Recommended Test2 bundle

=item * L<Test2::Tools::Subtest> - Core subtest functionality

=item * L<Test2::API> - Test2 API for intercepting events

=back

=head1 LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut

