package App::teai::Err;
use v5.36;

our $VERSION = '0.08';

sub fail ($code, $msg, %more) {
    die bless { %more, code => $code, msg => $msg }, __PACKAGE__;
}

sub code ($e) { $e->{code} }
sub msg  ($e) { $e->{msg} }

1;
__END__

=head1 NAME

App::teai::Err - error objects with an exit code

=head1 DESCRIPTION

The error type every module calls back or dies with. The CLI
prints C<teai: MSG> on stderr and exits with the code.

=over 4

=item C<fail($code, $msg, %more)>

Dies with an C<App::teai::Err> object: a blessed hash of C<code>,
C<msg> and C<%more> (such as C<refused>).

=item C<code($e)>

The exit code of error object C<$e>.

=item C<msg($e)>

The message of error object C<$e>.

=back

=head1 AUTHOR

vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut
