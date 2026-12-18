package Test2::Harness::UI::Controller::Query;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::UI::Queries;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Query' }

my %ALLOWED = (
    projects => {arg => 0},
);

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};
    my $res = resp(200);

    die error(404 => 'Missing route') unless $route;
    my $it   = $route->{name} or die error(400 => 'No query specified');
    my $spec = $ALLOWED{$it}  or die error(400);
    my $arg  = $route->{arg};
    die error(400 => 'Missing Argument') if $spec->{arg} && !defined($arg);

    my $q    = Test2::Harness::UI::Queries->new(config => $self->{+CONFIG});
    my $data = $q->$it($arg);

    $res->stream(
        content_type => 'application/x-jsonl',

        done  => sub { !@$data },
        fetch => sub {
            my $item = shift @$data or return;
            return encode_json($item) . "\n";
        },
    );

    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Query - Runs a named query.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</query/:name> and
C</query/:name/:arg>, streaming the results as JSON lines. C<:name> must be
one of the allowed methods of L<Test2::Harness::UI::Queries>. Only
C</query/projects> is allowed now.

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
