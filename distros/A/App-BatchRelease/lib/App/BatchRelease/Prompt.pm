package App::BatchRelease::Prompt 0.001;

# ABSTRACT: Ask a person a question, also when the output is redirected

use 5.040;
use warnings FATAL => 'all';
use re '/aasx';

use IO::Interactive::Tiny();
use IO::Prompter();


# Where a question goes when the output is redirected, and where the
# questions go when standard input is spoken for.  A test points it at a file.
our $TERMINAL = '/dev/tty';

sub ask ( $message, %options ) {
    my $tty;
    if ( !exists $options{-out} && output_is_redirected() && open( my $fh, '>>', $TERMINAL ) ) {    ## no critic (InputOutput::RequireBriefOpen)
        $tty = $options{-out} = $fh;
    }

    local *ARGV = join q{ }, @ARGV;
    my $answer = IO::Prompter::prompt( $message, %options );
    close($tty) or die "Cannot close $TERMINAL: $!\n" if $tty;
    return $answer;
}


# The handles go back to the caller, who asks its question through them.
sub at_terminal ($what) {
    open( my $in,  '<',  $TERMINAL ) or die "Cannot ask for $what at a terminal: $TERMINAL: $!\n";    ## no critic (InputOutput::RequireBriefOpen)
    open( my $out, '>>', $TERMINAL ) or die "Cannot ask for $what at a terminal: $TERMINAL: $!\n";    ## no critic (InputOutput::RequireBriefOpen)
    return ( -in => $in, -out => $out );
}


sub answers_from () {
    open( my $fh, '<', $TERMINAL ) or return '/dev/null';
    close $fh                      or return '/dev/null';
    return $TERMINAL;
}


sub interactive () {
    return IO::Interactive::Tiny::is_interactive() ? 1 : 0;
}


sub output_is_redirected () {
    return IO::Interactive::Tiny::is_interactive(*STDIN) && !IO::Interactive::Tiny::is_interactive();
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::BatchRelease::Prompt - Ask a person a question, also when the output is redirected

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use 5.040;
    use App::BatchRelease::Prompt;

    my $answer = App::BatchRelease::Prompt::ask('Go on? [y/N]');
    my $secret = App::BatchRelease::Prompt::ask( 'Password:', -echo => '*' );

=head1 DESCRIPTION

Every question that the program asks goes through L</ask>, over
L<IO::Prompter>.  The two problems that it solves are those that
C<trog-provisioner>'s C<Trog::Utils::prompt> solves, and in the same way.

=head1 FUNCTIONS

=head2 ask

C<($message, %options)>.  Asks the question C<$message>.  C<%options> go to
L<IO::Prompter> unchanged.

Returns an object, what the person typed, as L<IO::Prompter/prompt> returns
it: false when the input ended before an answer, and true for any line, an
empty one too.

    my $answer = App::BatchRelease::Prompt::ask( 'PAUSE password:', -echo => '*' );

For example, C<-echo>
masks what the person types, and C<-in> and C<-out> ask somewhere other than
standard input.

L<IO::Prompter> reads from C<*ARGV>, so it dies with C<Can't open *ARGV> in a
program that has arguments, such as the paths of checkouts.  This makes
C<*ARGV> C<local> to the call.

If standard input is a terminal and the output is not, for example under
C<&E<gt> file>, the question is asked at F</dev/tty>, and the answer is still
read from standard input.  Without that, L<IO::Prompter> shows neither the
question nor the masked echo, and the program waits with nothing on the
screen.  A C<-out> from the caller is used as given.

=head2 at_terminal

C<($what)>.

Returns a list, the options C<-in> and C<-out> for L</ask> that ask at
F</dev/tty>, for when standard input is spoken for, as when the credentials
came on it.

    my $answer = App::BatchRelease::Prompt::ask( 'Release? [y/N]', App::BatchRelease::Prompt::at_terminal('the confirmation') );

It dies, naming C<$what>, when there is no terminal.

=head2 answers_from

Returns a string, the path that a child process reads its answers from when
standard input is spoken for: F</dev/tty> when this process can open it, else
F</dev/null>,
where a question gets the end of the input and takes its default.  A process
with no controlling terminal can see F</dev/tty>, and even read its mode, and
still fails to open it, so this opens it to find out.

    my $stdin = App::BatchRelease::Prompt::answers_from();

=head2 interactive

Returns an integer: 1 when a person can answer a question on standard input,
because standard input and the selected output are both terminals, else 0.

    die "Pass --yes.\n" if !App::BatchRelease::Prompt::interactive();

A question that nobody
answers does not fail.  It stops the run until something kills it.  So a
caller asks this before it asks a question.

=head2 output_is_redirected

Returns a boolean, true when standard input is a terminal and the selected
output is not.  Then a person can type an answer but cannot see the question.

    my @out = App::BatchRelease::Prompt::output_is_redirected() ? ( -out => '/dev/tty' ) : ();

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::BatchRelease|App::BatchRelease>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/App-BatchRelease/issues>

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
