package Test2::Harness::UI::Controller::Resources;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::UI::UUID qw/uuid_lookup/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;
use Test2::Util::Times qw/render_duration/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

sub handle {
    my $self = shift;
    my ($route) = @_;

    $self->{+TITLE} = 'YathUI';

    my $req = $self->{+REQUEST};

    # Test run, Host, or resource instance
    my $id = $route->{id} or die error(404 => 'No id provided');

    # Specific instant
    my $batch = $route->{batch};
    $batch = undef unless $batch && looks_like_uuid($batch);

    if ($route->{data}) {
        return $self->data_stamps($req, $id) unless $batch;
        return $self->data($req, $id, $batch);
    }

    my $res = resp(200);
    $res->add_css('view.css');
    $res->add_css('resources.css');
    $res->add_js('resources.js');
    $res->add_js('runtable.js');

    my $tx = Text::Xslate->new(path => [share_dir('templates')]);

    my $base_uri  = $req->base->as_string;
    my $stamp_uri = join '/' => $base_uri . 'resources', 'data', $id;
    my $res_uri   = join '/' => $base_uri . 'resources', $id;
    $stamp_uri =~ s{/$}{}g;
    $res_uri   =~ s{/$}{}g;

    my $content = $tx->render(
        'resources.tx',
        {
            user      => $req->user,
            base_uri  => $req->base->as_string,
            stamp_uri => $stamp_uri,
            res_uri   => $res_uri,
            tailing   => $batch ? 0      : 1,
            selected  => $batch ? $batch : undef,
        }
    );

    $res->raw_body($content);
    return $res;
}

sub get_thing {
    my $self = shift;
    my ($id) = @_;

    my $thing;
    my $search_args = {};

    if ($thing = $self->find_uuid(runs => $id)) {
        $search_args->{run_id} = $thing->field('run_id');
    }
    elsif ($thing = $self->find_uuid(hosts => $id) || $self->orm->handle('hosts')->where({hostname => $id})->first) {
        $search_args->{host_id} = $thing->field('host_id');
    }
    else {
        die error(404 => 'No run or host has this id or hostname');
    }

    return ($thing, $search_args);
}

# The stamps after the batch the browser saw last, oldest first.
sub get_stamps {
    my $self = shift;
    my ($search_args, $since) = @_;

    my $orm   = $self->orm;
    my %where = %$search_args;

    my $where = \%where;
    if ($since) {
        die error(400 => "'since' must be a batch id") unless looks_like_uuid($since);

        # The sweeper deletes old batches. The browser stops polling on a 404.
        my $last = $orm->handle('resource_batch')->where({%where, resource_batch_id => $since})->first;
        die error(404 => "The batch named by 'since' is gone") unless $last;

        # Batches can share a stamp, so the id breaks ties.
        my ($stamp, $id) = $last->fields(qw/stamp resource_batch_id/);
        $where = {%where, -or => [{stamp => {'>' => $stamp}}, {stamp => $stamp, resource_batch_id => {'>' => $id}}]};
    }

    my @rows = $orm->handle('resource_batch')->where($where)->fields(['resource_batch_id', 'stamp'])->order_by([qw/stamp resource_batch_id/])->all;
    return [map { [$_->field('resource_batch_id'), $_->utc_datetime('stamp')->strftime('%Y-%m-%dT%H:%M:%S.%3NZ')] } @rows];
}

# The browser polls this with the last batch id it saw as 'since'. It ends with {complete => 1} once nothing more can come.
sub data_stamps {
    my $self = shift;
    my ($req, $id) = @_;

    my ($thing, $search_args) = $self->get_thing($id);
    my $since = $req->parameters->{since};

    my @out;
    push @out => {run_id  => $search_args->{run_id}}  if $search_args->{run_id}  && !$since;
    push @out => {host_id => $search_args->{host_id}} if $search_args->{host_id} && !$since;

    my $stamps = $self->get_stamps($search_args, $since);
    push @out => {stamps => $stamps} if @$stamps;

    push @out => {complete => 1} if $search_args->{run_id} && $thing->complete;

    my $res = resp(200);
    $res->header('Cache-Control' => 'no-store');
    $res->content_type('application/x-jsonl; charset=utf-8');
    $res->body(join '' => map { encode_json($_) . "\n" } @out);
    return $res;
}

sub data {
    my $self = shift;
    my ($req, $id, $batch) = @_;

    my $res = resp(200);
    my (undef, $search_args) = $self->get_thing($id);

    $res->content_type('application/json');
    $res->raw_body({
        resources => $self->render_stamp_resources(search_args => $search_args, batch => $batch),
    });

    return $res;
}

sub render_stamp_resources {
    my $self   = shift;
    my %params = @_;

    my $search_args = $params{search_args};
    my $batch_id    = $params{batch};

    # Only a batch of the run or host in the URL.
    my $orm   = $self->orm;
    my $batch = uuid_lookup($batch_id, $self->{+CONFIG}->legacy_uuid_lookup, sub { $orm->handle('resource_batch')->where({%$search_args, resource_batch_id => $_[0]})->first }) or return [];

    my @res_list;
    my $resources = $orm->handle('resources')->where({resource_batch_id => $batch->field('resource_batch_id')})->order_by({-asc => 'batch_ord'});
    while (my $res = $resources->next) {
        push @res_list => $self->render_resource($res);
    }

    return \@res_list;
}

sub render_resource {
    my $self = shift;
    my ($r) = @_;

    my $data = $r->field('data');

    for my $group (@{$data || []}) {
        for my $table (@{$group->{tables} || []}) {
            for my $row (@{$table->{rows} || []}) {
                my @formats = @{$table->{format} || []};

                for my $item (@{$row || []}) {
                    my $format = shift @formats or next;

                    unless ($format eq 'duration') {
                        $item = "$item (unsupported format '$format')";
                        next;
                    }

                    $item = render_duration($item);
                }
            }
        }
    }

    return {resource => $r->field('module'), groups => $data};
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Resources - Shows the resource snapshots sent during runs.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. With C<--yathui-resources>, yath sends
snapshots of its resources, such as job slots, while a run goes. C<:id> is a
run, or a host by id or name. C<:batch> names one snapshot. Without it the
page follows the newest.

=over 4

=item C</resources/:id>

=item C</resources/:id/:batch>

Returns the HTML page.

=item C</resources/data/:id>

Returns the snapshot times as JSON lines, as UTC ISO 8601 text. With
C<?since=:batch> it returns only the batches after that one, in stamp order
with ties broken by id. If that batch is not one of the run's or host's, as
when the sweeper deleted it, it answers 404, and the page stops polling. The
last line is C<{"complete":1}> once the run is complete.

=item C</resources/data/:id/:batch>

Returns one snapshot as JSON.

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
