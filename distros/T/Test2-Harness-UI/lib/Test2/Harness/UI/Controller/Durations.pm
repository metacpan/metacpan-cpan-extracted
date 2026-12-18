package Test2::Harness::UI::Controller::Durations;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util::JSON qw/encode_json encode_pretty_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Durations' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};

    my $res = resp(200);

    my $user = $req->user;

    die error(404 => 'Missing route') unless $route;
    my $project_name = $route->{project} or die error(404 => 'No project');
    my $short        = $route->{short}  || 15;
    my $medium       = $route->{medium} || 30;
    my $median       = $route->{median} || 0;
    my $username     = $route->{user};

    my $days = $req->parameters->{days} // 7;
    die error(400 => "'days' must be a whole number from 1 to 365") unless $days =~ m/^[0-9]+\z/ && $days >= 1 && $days <= 365;

    my $project = $self->orm->handle('projects')->where({name => $project_name})->first;

    my $data = {};
    if ($project) {
        $data = $project->durations(
            short  => $short,
            medium => $medium,
            median => $median,
            user   => $username,
            days   => $days,
        );
    }

    my $ct         = lc($req->parameters->{'content-type'} || $req->parameters->{'Content-Type'} || '');
    my $wants_json = $ct eq 'application/json';
    $res->content_type($wants_json ? 'application/json' : 'text/html; charset=utf-8');

    if ($wants_json) {
        $res->raw_body($data);
    }
    else {
        $res->raw_body("<pre>" . encode_pretty_json($data) . "</pre>");
    }

    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Durations - Returns a project's test durations.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves the result of C<durations()> on the
project (L<Test2::Harness::UI::ORM::Table::Project>): the longest duration of
each test file over the runs added in the last C<days> days (7 by default).
The result is JSON if the C<content-type> query parameter is
C<application/json>, and otherwise an HTML page showing the JSON.

=for highlighter language=text

    /durations/My-Dist?content-type=application/json&days=30

The C<days> query parameter takes the number of days, from 1 to 365. Any
other value gets a 400.

=over 4

=item C</durations/:project>

=item C</durations/:project/:short/:medium>

Each test file as C<SHORT>, C<MEDIUM>, or C<LONG>. A file is short under
C<:short> seconds and medium under C<:medium> seconds. The defaults are 15
and 30.

=item C</durations/:project/median>

=item C</durations/:project/median/:user>

The longest duration of each test file in seconds, from the runs of C<:user>
when given, as C<< {lookup => {file => seconds}, sorted => [files, slowest first]} >>.

=back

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
