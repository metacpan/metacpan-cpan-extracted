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
