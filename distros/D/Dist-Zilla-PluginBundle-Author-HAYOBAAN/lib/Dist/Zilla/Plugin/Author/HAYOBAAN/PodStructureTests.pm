package Dist::Zilla::Plugin::Author::HAYOBAAN::PodStructureTests;
use strict;
use warnings;

# ABSTRACT: Add author tests for the structure of the POD
our $VERSION = '0.017'; # VERSION

use Moose;
with 'Dist::Zilla::Role::FileGatherer', 'Dist::Zilla::Role::PrereqSource';

use Dist::Zilla::File::InMemory;
use Data::Section 0.004 -setup;

sub gather_files {
  my $self = shift;

  $self->add_file(Dist::Zilla::File::InMemory->new(
    name    => 'xt/author/pod-structure.t',
    content => ${ $self->section_data('xt/author/pod-structure.t') },
  ));
  return;
}

sub register_prereqs {
  my $self = shift;

  return $self->zilla->register_prereqs(
    {
      type  => 'requires',
      phase => 'develop',
    },
    'File::Find' => '0',
    'Test::More' => '0',
  );
}

#pod =pod
#pod
#pod =head1 USAGE
#pod
#pod Add the following to your F<dist.ini>:
#pod
#pod   [Author::HAYOBAAN::PodStructureTests]
#pod
#pod =head1 DESCRIPTION
#pod
#pod Adds the author test F<xt/author/pod-structure.t>. It checks the POD of the modules in F<lib>, and
#pod of the Perl scripts in F<bin> and F<script>. The test runs on the built distribution, so it sees the
#pod sections that L<Pod::Weaver> adds. It checks that:
#pod
#pod =for :list
#pod * the POD has the sections NAME, SYNOPSIS (or USAGE), DESCRIPTION (or
#pod OVERVIEW), AUTHOR (or AUTHORS), and COPYRIGHT AND LICENSE;
#pod * no section appears twice;
#pod * no paragraph outside a list starts with C<* >. Such a paragraph is meant as
#pod a list item, for instance after a C<=for :list> whose items are separated by
#pod blank lines, but shows a literal C<*>;
#pod * NAME is the name of the module or script, a hyphen and what it does:
#pod C<name - does something>;
#pod * the description in the NAME of a script in F<bin> or F<script> follows the
#pod convention of man pages, as in C<ls - list directory contents>. It starts with
#pod a lowercase letter, usually a verb. A first word with more capitals, such as
#pod C<DNG> or C<ExifTool>, may start with a capital. It doesn't start with
#pod C<Script to>, and doesn't end with a full stop;
#pod * the SYNOPSIS of a script in F<bin> or F<script>, also in a subdirectory,
#pod holds only its usage lines. Each starts with the script's name, or with a command that pipes
#pod into it. A line indented further continues the usage line above it. Options go
#pod in the OPTIONS section, and other arguments in an ARGUMENTS section;
#pod * such a script has an OPTIONS section, with an item for each option written
#pod as C<=item BE<lt>--longE<gt>, BE<lt>-sE<gt> IE<lt>ARGE<gt>>: the long form
#pod first, and the argument, if any, after each form. There are items for
#pod C<BE<lt>--helpE<gt>, BE<lt>-hE<gt>> and C<BE<lt>--versionE<gt>>;
#pod * the authors have the layout Pod::Weaver gives them: one author is a
#pod paragraph in an AUTHOR section, more authors are a list in an AUTHORS
#pod section, with an C<=item *> per author;
#pod * each author is written as C<Name (user at domain)>, or as C<Name> for an
#pod author without a public address;
#pod * the POD holds no e-mail addresses, except ones at the reserved example
#pod domains (such as C<example.com>). Write an address as C<user at domain> in
#pod the C<author> lines of F<dist.ini>, so scrapers don't find it.
#pod
#pod =cut

#pod =for Pod::Coverage gather_files register_prereqs
#pod
#pod =cut

__PACKAGE__->meta->make_immutable;
no Moose;
1;

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::Plugin::Author::HAYOBAAN::PodStructureTests - Add author tests for the structure of the POD

=head1 VERSION

version 0.017

=head1 DESCRIPTION

Adds the author test F<xt/author/pod-structure.t>. It checks the POD of the modules in F<lib>, and
of the Perl scripts in F<bin> and F<script>. The test runs on the built distribution, so it sees the
sections that L<Pod::Weaver> adds. It checks that:

=over 4

=item *

the POD has the sections NAME, SYNOPSIS (or USAGE), DESCRIPTION (or

OVERVIEW), AUTHOR (or AUTHORS), and COPYRIGHT AND LICENSE;

=item *

no section appears twice;

=item *

no paragraph outside a list starts with C<* >. Such a paragraph is meant as

a list item, for instance after a C<=for :list> whose items are separated by
blank lines, but shows a literal C<*>;

=item *

NAME is the name of the module or script, a hyphen and what it does:

C<name - does something>;

=item *

the description in the NAME of a script in F<bin> or F<script> follows the

convention of man pages, as in C<ls - list directory contents>. It starts with
a lowercase letter, usually a verb. A first word with more capitals, such as
C<DNG> or C<ExifTool>, may start with a capital. It doesn't start with
C<Script to>, and doesn't end with a full stop;

=item *

the SYNOPSIS of a script in F<bin> or F<script>, also in a subdirectory,

holds only its usage lines. Each starts with the script's name, or with a command that pipes
into it. A line indented further continues the usage line above it. Options go
in the OPTIONS section, and other arguments in an ARGUMENTS section;

=item *

such a script has an OPTIONS section, with an item for each option written

as C<=item BE<lt>--longE<gt>, BE<lt>-sE<gt> IE<lt>ARGE<gt>>: the long form
first, and the argument, if any, after each form. There are items for
C<BE<lt>--helpE<gt>, BE<lt>-hE<gt>> and C<BE<lt>--versionE<gt>>;

=item *

the authors have the layout Pod::Weaver gives them: one author is a

paragraph in an AUTHOR section, more authors are a list in an AUTHORS
section, with an C<=item *> per author;

=item *

each author is written as C<Name (user at domain)>, or as C<Name> for an

author without a public address;

=item *

the POD holds no e-mail addresses, except ones at the reserved example

domains (such as C<example.com>). Write an address as C<user at domain> in
the C<author> lines of F<dist.ini>, so scrapers don't find it.

=back

=head1 USAGE

Add the following to your F<dist.ini>:

  [Author::HAYOBAAN::PodStructureTests]

=for Pod::Coverage gather_files register_prereqs

=head1 BUGS

Please report any bugs or feature requests on the bugtracker
L<website|https://github.com/HayoBaan/Dist-Zilla-PluginBundle-Author-HAYOBAAN/issues>.

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHOR

Hayo Baan (it at hayobaan.nl)

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2014–2026 by Hayo Baan.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut

__DATA__
__[ xt/author/pod-structure.t ]__
use strict;
use warnings;
use Test::More;
use File::Find;

# Returns the content of a file, decoded from UTF-8 when it is valid UTF-8
sub read_file {
    my ($file) = @_;

    open my $fh, '<:raw', $file or die "Can't read $file: $!";
    my $content = do { local $/ = undef; <$fh> };
    utf8::decode($content);
    return $content;
}

# Returns the name of a module (from its path) or of a script
sub pod_name {
    my ($file) = @_;

    return $file =~ m{^lib/(.+)\.pm$} ? $1 =~ s{/}{::}gr : $file =~ s{.*/}{}r;
}

# Returns the start of each paragraph that starts with "* " outside a list or
# region. Such a paragraph is meant as a list item, but shows a literal "*".
sub stray_items {
    my ($pod) = @_;

    my ($depth, @items) = (0);
    for my $paragraph (split /\n[ \t]*\n/, $pod) {
        if ($paragraph =~ /^=(?:over|begin)\b/) {
            $depth++;
        } elsif ($paragraph =~ /^=(?:back|end)\b/) {
            $depth-- if $depth > 0;
        } elsif (!$depth && $paragraph =~ /^\*\s+(\S.{0,39})/) {
            push(@items, "* $1" =~ s/\s*\n.*//sr);
        }
    }
    return @items;
}

# Returns the problems with the AUTHOR or AUTHORS section
sub author_problems {
    my ($section) = @_;

    my @headings = grep { exists $section->{$_} } ('AUTHOR', 'AUTHORS');
    return ('no AUTHOR section') if !@headings;
    return ('both an AUTHOR and an AUTHORS section') if @headings > 1;
    my $heading = $headings[0];
    # The authors are the paragraphs, without the list commands
    my $text = $section->{$heading};
    my $is_list = $text =~ /^=over\b/m;
    my $items = () = $text =~ /^=item[ \t]+\*[ \t]*$/mg;
    $text =~ s/^=(?:over|back|item)\b.*$//mg;
    my @authors = grep { /\S/ } split(/\n\s*\n/, $text);
    s/^\s+|\s+$//g for @authors;
    return ("the $heading section is empty") if !@authors;

    my @problems;
    my $expected = @authors == 1 ? 'AUTHOR' : 'AUTHORS';
    push(@problems, "the section with " . (@authors == 1 ? 'one author' : scalar(@authors) . ' authors')
        . " is $heading, but should be $expected") if $heading ne $expected;
    # The layout Pod::Weaver writes: one author as a paragraph, more as a list with an item per author
    if (@authors == 1) {
        push(@problems, 'a single author is written as a paragraph, not as a list') if $is_list;
    } elsif (!$is_list || $items != @authors) {
        push(@problems, 'several authors are written as a list: =over 4, then =item * and the author for each '
            . 'author, and =back');
    }
    # A name holds letters (with accents), spaces, dots, hyphens, and apostrophes
    push(@problems, map { "author '$_' isn't written as 'Name' or 'Name (user at domain)'" }
        grep { !/^\p{L}[\p{L}\p{M}.' -]*?(?: \([^\s()\@]+ at [^\s()\@]+\.[^\s()\@]+\))?$/ } @authors);
    return @problems;
}

# Returns the problems with the description of a script, after its name in the
# NAME section. It follows the convention of man pages: it starts with a
# lowercase letter, or with a word with more capitals, such as DNG. It doesn't
# start with "Script to" or end with a full stop.
sub description_problems {
    my ($description) = @_;

    my @problems;
    push(@problems, "the description '$description' starts with 'Script to'") if $description =~ /^script to\b/i;
    push(@problems, "the description '$description' starts with a capital") if $description =~ /^[[:upper:]][[:lower:]]*\b/;
    push(@problems, "the description '$description' ends with a full stop") if $description =~ /\.$/;
    return @problems;
}

# Returns the problems with the SYNOPSIS of a script: each line must be a usage
# line, starting with the script's name, or with a command that pipes into it.
# A line indented further than the first one continues the usage line above it.
sub synopsis_problems {
    my ($name, $synopsis) = @_;

    my @lines = grep { /\S/ } split(/\n/, $synopsis);
    return if !@lines;
    my ($indent) = $lines[0] =~ /^(\s*)/;
    my @problems;
    for my $line (@lines) {
        my ($line_indent, $text) = $line =~ /^(\s*)(.*?)\s*$/;
        next if length($line_indent) > length($indent);
        push(@problems, "the SYNOPSIS line '$text' isn't a usage line of $name (options go in the OPTIONS section)")
            if $text !~ /^(?:.*\|\s*)?\Q$name\E(?:\s|$)/;
    }
    return @problems;
}

# Returns the problems with the OPTIONS section of a script: its items must be
# written as B<--long>, B<-s> I<ARG>, and there must be items for --help and
# --version. List items in the descriptions (=item * or a number) aren't
# options.
sub options_problems {
    my ($options) = @_;

    return ('no OPTIONS section') if !defined $options;
    my @items = grep { !/^(?:\*|\d+\.?)(?:\s|$)/ } $options =~ /^=item[ \t]+(.*?)[ \t]*$/mg;
    my $form = qr/B<--?(?:\[no-\])?\w[\w-]*>(?:[ =]I<[^<>]+>)?/;
    my @problems;
    for my $item (@items) {
        if ($item !~ /^$form(?:, $form)*$/) {
            push(@problems, "the option item '$item' isn't written as B<--long>, B<-s> I<ARG>");
        } elsif ($item =~ /B<-\w>.*B<--/) {
            push(@problems, "the option item '$item' doesn't have its long form first");
        }
    }
    push(@problems, map { "no '=item $_' in the OPTIONS section" } grep { my $item = $_; !grep { $_ eq $item } @items }
        ('B<--help>, B<-h>', 'B<--version>'));
    return @problems;
}

# Returns the problems with the POD structure of a module or script
sub pod_problems {
    my ($file) = @_;

    my $content = read_file($file);
    my $pod = join("\n", $content =~ /^(=(?!cut\b)\w.*?)(?:^=cut\b|\z)/msg);
    my (%section, %count);
    while ($pod =~ /^=head1\s+(.+?)\s*\n(.*?)(?=^=head1\s|\z)/msg) {
        $section{$1} = $2;
        $count{$1}++;
    }
    # Each section, or one of its alternatives
    my @required = (['NAME'], ['SYNOPSIS', 'USAGE'], ['DESCRIPTION', 'OVERVIEW'], ['COPYRIGHT AND LICENSE']);
    my @problems = map { "no $_->[0] section" . (@$_ > 1 ? " (or $_->[1])" : '') }
        grep { my $names = $_; !grep { exists $section{$_} } @$names } @required;
    push(@problems, map { "$count{$_} $_ sections" } grep { $count{$_} > 1 } sort keys %count);
    push(@problems, map { "'$_' looks like a list item, but isn't in a list" } stray_items($pod));
    push(@problems, author_problems(\%section));
    my $name = pod_name($file);
    push(@problems, "the NAME section isn't '$name - what it does'")
        if exists $section{NAME} && $section{NAME} !~ /^\s*\Q$name\E - \S/;
    # A script in bin or script, also in a subdirectory, is a command
    if ($file =~ m{^(?:bin|script)/}) {
        my ($description) = ($section{NAME} // '') =~ /^\s*\Q$name\E - (.*?)\s*$/s;
        push(@problems, description_problems($description =~ s/\s+/ /gr)) if defined $description;
        push(@problems, synopsis_problems($name =~ s/^git-/git /r, $section{SYNOPSIS} // $section{USAGE} // ''));
        push(@problems, options_problems($section{OPTIONS}));
    }
    my @addresses = grep { !/\@(?:(?:[\w-]+\.)*example\.(?:com|net|org)|[\w.-]+\.(?:example|test|invalid|localhost))$/i }
        $pod =~ /([\w.+-]+\@[\w-]+(?:\.[\w-]+)+)/g;
    push(@problems, map { "e-mail address $_ in the POD (write it as user at domain)" } @addresses);
    return @problems;
}

my @files;
find({ no_chdir => 1, wanted => sub { push(@files, $_) if -f $_ && /\.pm$/ } }, 'lib') if -d 'lib';
find({ no_chdir => 1, wanted => sub {
    return if !-f $_ || -l $_;
    open my $fh, '<', $_ or die "Can't read $_: $!";
    my $first_line = <$fh> // '';
    push(@files, $_) if $first_line =~ /\A#!\s*(?:\S*\/env\s+)?\S*perl/;
} }, grep { -d } qw(bin script));
plan skip_all => 'No modules or scripts found' if !@files;

binmode(Test::More->builder->$_, ':encoding(UTF-8)') for qw(output failure_output todo_output);
plan tests => scalar @files;
for my $file (sort @files) {
    my @problems = pod_problems($file);
    ok(!@problems, "$file has the standard POD structure") or diag(join("\n", map { "$file: $_" } @problems));
}
