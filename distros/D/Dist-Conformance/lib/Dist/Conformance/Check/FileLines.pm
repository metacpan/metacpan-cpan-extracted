package Dist::Conformance::Check::FileLines 0.012;

# ABSTRACT: A text file has each line that the flavor names

use 5.040;
use warnings FATAL => 'all';
use re '/aasx';
use Mojo::Base 'Dist::Conformance::Check', -signatures;

use Dist::Conformance::Schema();


my $LINE_RX     = qr/\A[^\n\r]+\z/;
my $PREAMBLE_RX = qr/\n\z/;

sub config_schema ($) {
    return {
        required   => [qw{file lines}],
        properties => {
            file     => $Dist::Conformance::Schema::PATH,
            lines    => { type => 'array',  minItems => 1, items => { type => 'string', pattern => "$LINE_RX" } },
            preamble => { type => 'string', pattern  => "$PREAMBLE_RX" },
        },
    };
}

# The lines of C<$lines> that C<$text> does not have, in the order of C<$lines>.
my sub absent ( $lines, $text ) {
    my %has = map { s/\s+\z//r => 1 } split m/\n/, $text;
    return grep { !$has{$_} } @$lines;
}

sub check ( $self, $snapshot ) {
    my $file   = $self->config->{file};
    my $text   = $snapshot->content($file) // return ( 'fail', "$file is missing" );
    my @absent = absent( $self->config->{lines}, $text );
    return ( 'fail', "$file lacks " . join ', ', @absent ) if @absent;
    return ( 'pass', "$file has every line" );
}

sub update ( $self, $update ) {
    my ( $file, $preamble ) = @{ $self->config }{qw{file preamble}};
    my $text   = $update->snapshot->content($file);
    my @absent = absent( $self->config->{lines}, $text // q{} );
    return if !@absent;

    my $added = ( $preamble // q{} ) . join q{}, map { "$_\n" } @absent;
    return $update->write( $file, $added ) if !defined $text;
    $text .= "\n"                          if $text !~ m/\n\z/;
    return $update->write( $file, "$text\n$added" );
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Conformance::Check::FileLines - A text file has each line that the flavor names

=head1 VERSION

version 0.012

=head1 DESCRIPTION

A file that the repository owns, such as F<.gitignore>, where the standard
needs some lines and the rest is the repository's.  The check passes when the
file has each line of C<lines>.  A line of the file counts without its line
ending and its trailing white space, and it must equal the line of the flavor.
A line that only contains it, or a comment that names it, does not count.

The update adds the lines that the file lacks at its end, after a blank line
and the C<preamble>, and keeps the rest of the file as it is.  It creates a
missing file with the preamble and the lines.  So in a flavor that also writes
the file from a template, give this check a name that sorts after that check,
because the checks run in the order of their names.

=head1 IN A FLAVOR

    checks:
      GitIgnore:
        module: FileLines
        file: .gitignore
        lines:
          - .claude/worktrees/
        preamble: |
          # Claude Code makes a worktree here for each agent that it isolates.

=head1 CONFIGURATION

=over

=item file

Required.  The path of the file.

=item lines

Required.  The lines that the file must have, at least one, each without a
newline.

=item preamble

Text that the update writes above the lines that it adds, such as a comment
that says why they are there.  It ends with a newline.

=back

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<Dist::Conformance|Dist::Conformance>

=item *

L<Dist::Conformance::Check>

=item *

L<Dist::Conformance::Check::ToolConfiguration>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/Dist-Conformance/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
