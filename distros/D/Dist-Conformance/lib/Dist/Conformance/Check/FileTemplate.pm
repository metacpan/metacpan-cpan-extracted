package Dist::Conformance::Check::FileTemplate 0.012;

# ABSTRACT: A file is its template, with the variables filled in

use 5.040;
use warnings FATAL => 'all';
use re '/aasx';
use Mojo::Base 'Dist::Conformance::Check', -signatures;

use Dist::Conformance::Schema();


sub config_schema ($) {
    return {
        required   => [qw{file template}],
        properties => {
            file     => $Dist::Conformance::Schema::PATH,
            template => $Dist::Conformance::Schema::PATH,
            replace  => { type => 'boolean', default => 0 },
        },
    };
}

sub check ( $self, $snapshot ) {
    my ( $file, $template ) = @{ $self->config }{qw{file template}};
    my ( $text, @unfilled ) = $self->template($template);
    return ( 'fail', "$template needs the variables " . join( ', ', @unfilled ) . ' in .conformance.yml' ) if @unfilled;
    my $have = $snapshot->content($file) // return ( 'fail', "$file is missing" );
    return ( 'fail', "$file differs from $template" ) if $have ne $text;
    return ( 'pass', "$file is $template" );
}

sub update ( $self, $update ) {
    my ( $file, $template, $replace ) = @{ $self->config }{qw{file template replace}};
    my $have = $update->snapshot->content($file);
    return $self->write_template( $update, $file, $template ) if !defined $have || $replace;

    my ($text) = $self->template($template);
    return if $have eq $text;
    $update->by_hand("$file differs from $template: move what it says that the template lacks to where it belongs, then replace it with the template");
    return;
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Conformance::Check::FileTemplate - A file is its template, with the variables filled in

=head1 VERSION

version 0.012

=head1 DESCRIPTION

A file that the standard owns whole, such as a F<CLAUDE.md> that only imports
F<AGENTS.md>.  The check passes when the file is its template, byte for byte,
with the variables of F<.conformance.yml> filled in.  It fails when the file is
missing, when it differs, and when a placeholder of the template has no
variable.

The update writes a missing file from its template.  It does not replace a file
that differs, unless C<replace> is true.  A file that differs can hold text
that the repository needs, such as the instructions of an old F<CLAUDE.md>, so
the update tells a person to move that text first.

=head1 IN A FLAVOR

    checks:
      ClaudeImport:
        module: FileTemplate
        file: CLAUDE.md
        template: templates/CLAUDE.md

=head1 CONFIGURATION

=over

=item file

Required.  The path of the file.

=item template

Required.  The path of the template in the standards.

=item replace

Whether an update overwrites a file that differs.  Default false.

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
