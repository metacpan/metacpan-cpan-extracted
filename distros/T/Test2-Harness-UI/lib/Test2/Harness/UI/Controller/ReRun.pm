package Test2::Harness::UI::Controller::ReRun;
use strict;
use warnings;

our $VERSION = '0.001000';

use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util::JSON qw/encode_json encode_pretty_json decode_json/;
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Util qw/shown_error/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Rerun' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};
    my $res = resp(200);
    $res->header('Cache-Control' => 'no-store');

    die error(404 => 'Missing route') unless $route;
    my $run_id       = $route->{run_id};
    my $project_name = $route->{project};
    my $username     = $route->{username};

    if ($run_id) {
        looks_like_uuid($run_id) or die error(404 => "Invalid run id");
    }

    die error(404 => 'No source') unless $run_id || ($project_name && $username);
    my $run;
    my $ok = eval {
        $run = $self->orm->vague_run_search(
            query => {},

            username           => $username,
            project_name       => $project_name,
            source             => $run_id,
            legacy_uuid_lookup => $self->{+CONFIG}->legacy_uuid_lookup,
        );
        1;
    };
    my $err = $@;
    die error(400 => "Invalid Request: " . shown_error($self->{+CONFIG}, $err, keep_message => 1)) unless $ok;
    die error(404 => 'No Data')                                                                    unless $run;

    my $data = $run->rerun_data;

    $res->content_type('application/json');
    $res->raw_body($data);
    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::ReRun - Returns what yath needs to run a run's tests again.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</rerun/:run_id>, and
C</rerun/:project/:username> for that user's latest run in the project. It
returns C<rerun_data()> of the run (L<Test2::Harness::UI::ORM::Table::Run>)
as JSON.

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
