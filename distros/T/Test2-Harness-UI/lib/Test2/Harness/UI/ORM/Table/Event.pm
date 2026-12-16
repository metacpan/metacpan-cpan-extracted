package Test2::Harness::UI::ORM::Table::Event;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL qw/:table :row/;

table events => sub {
    type $_ => 'UUID' for qw/event_id job_key parent_id trace_id/;
    type $_ => 'JSON' for qw/facets orphan/;
    fk events => {parent_id => 'event_id'};

    schema {
        column event_id    => sub { type 'UUID';       primary_key };
        column job_key     => sub { type 'UUID';       not_null; references 'jobs', 'job_key', {on_delete => 'cascade'} };
        column event_ord   => sub { db_type 'bigint';  not_null };
        column insert_ord  => sub { db_type 'bigint';  identity };
        column is_subtest  => sub { db_type 'boolean'; not_null; default \'FALSE' };
        column is_diag     => sub { db_type 'boolean'; not_null; default \'FALSE' };
        column is_harness  => sub { db_type 'boolean'; not_null; default \'FALSE' };
        column is_time     => sub { db_type 'boolean'; not_null; default \'FALSE' };
        column has_binary  => sub { db_type 'boolean'; not_null; default \'FALSE' };
        column stamp       => sub { db_type 'timestamp' };
        column parent_id   => sub { type 'UUID' };
        column trace_id    => sub { type 'UUID' };
        column nested      => sub { db_type 'integer'; default 0 };
        column facets      => sub { type 'JSON' };
        column facets_line => sub { db_type 'bigint' };
        column orphan      => sub { type 'JSON' };
        column orphan_line => sub { db_type 'bigint' };

        # MySQL numbers insert_ord only when it leads a key.
        add_index ['insert_ord', 'job_key']          => {name => 'events_insert_ord_job_key', unique => 1, dialect => {any_mysql => {}, any => undef}};
        add_index ['job_key', 'nested', 'event_ord'] => {name => 'event_job_nested_ord'};
        add_index 'parent_id'                        => {name => 'event_parent'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

row {
    parent 'Test2::Harness::UI::ORM::Row';
};

no DBIx::QuickORM::DSL;

use Test2::Harness::UI::Util::ImportModes();
use Test2::Formatter::Test2::Composer();

sub in_mode {
    my $self = shift;
    return Test2::Harness::UI::Util::ImportModes::event_in_mode(event => $self, @_);
}

sub parent {
    my $self = shift;
    return undef unless defined $self->field('parent_id');
    return $self->follow_fk('events', link => {parent_id => 'event_id'})->one;
}

sub TO_JSON {
    my $self = shift;
    my $out  = $self->SUPER::TO_JSON();
    $out->{lines} = Test2::Formatter::Test2::Composer->render_super_verbose($out->{facets});
    return $out;
}

# Every field but orphan, which can be large. Event lists select these and get the orphan flag from orphan_ids().
sub line_fields {
    my $class = shift;
    my ($orm) = @_;
    return [grep { $_ ne 'orphan' } sort keys %{$orm->db_map->table_ref('events')->{fields}}];
}

sub orphan_ids {
    my $class = shift;
    my ($events) = @_;
    return {map { ($_->field('event_id') => 1) } $events->and({orphan => {'!=' => undef}})->fields(['event_id'])->all};
}

sub st_line_data {
    my $self = shift;
    my $out  = $self->line_data(@_);
    $out->{loading_subtest} = 1;
    return $out;
}

sub line_data {
    my $self   = shift;
    my %params = @_;

    # When has_orphan is given, the orphan is not read, and an event without facets shows an empty HARNESS line.
    my $flag_only = exists $params{has_orphan};

    my ($facets, $has_binary, $parent_id, $nested, $event_id) = $self->fields(qw/facets has_binary parent_id nested event_id/);
    my $orphan = $flag_only ? undef : $self->field('orphan');

    my %out = (
        lines    => Test2::Formatter::Test2::Composer->render_super_verbose($facets // $orphan),
        facets   => $facets                                      ? 1 : 0,
        orphan   => ($flag_only ? $params{has_orphan} : $orphan) ? 1 : 0,
        nested   => $nested // 0,
        event_id => $event_id,
    );

    if ($has_binary) {
        for my $binary ($self->follow_fk('binaries')->fields([qw/binary_id filename is_image/])->order_by('binary_id')->all) {
            push @{$out{lines}} => ['binary', $binary->field('is_image') ? 'IMAGE' : 'BINARY', $binary->field('filename'), $binary->field('binary_id')];
        }
    }

    $out{parent_id} = $parent_id if $parent_id;
    $out{is_parent} = ($facets && $facets->{parent}) ? 1                                   : 0;
    $out{is_fail}   = ($facets && $facets->{assert}) ? ($facets->{assert}->{pass} ? 0 : 1) : undef;

    return \%out;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Event - The events table.

=head1 DESCRIPTION

An event of a job, with its facets. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SYNOPSIS

    my $event = $orm->find(events => $event_id);

    my $line   = $event->line_data;
    my $parent = $event->parent;    # the subtest event holding it, or undef

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $event->in_mode(mode => $mode, ...)

Returns true if a run in that mode keeps the event. It takes the arguments of
C<event_in_mode()> in L<Test2::Harness::UI::Util::ImportModes>.

=item $parent = $event->parent

Returns the event's parent event, or undef if it has none.

=item $hashref = $event->TO_JSON

Returns the event as L<Test2::Harness::UI::ORM::Row> does, plus C<lines>,
the facets rendered for display.

=item $hashref = $event->line_data

=item $hashref = $event->line_data(has_orphan => $bool)

Returns what the event list shows for the event: its rendered C<lines> (with
one line per binary), whether it has C<facets> and an C<orphan>,
C<parent_id>, C<nested>, C<event_id>, C<is_parent>, and C<is_fail>.

B<Arguments:>

=over 4

=item * has_orphan => $bool - Optional: Whether the event has an orphan. When it is given, the orphan is not read, and an event without facets shows an empty HARNESS line.

=back

=item $hashref = $event->st_line_data

=item $hashref = $event->st_line_data(has_orphan => $bool)

Returns C<line_data()> with C<loading_subtest> set.

=item $arrayref = Test2::Harness::UI::ORM::Table::Event->line_fields($orm)

Returns the names of every events field but C<orphan>, which can be large.

=item $hashref = Test2::Harness::UI::ORM::Table::Event->orphan_ids($handle)

Returns C<< {$event_id => 1} >> for each event of the handle that has an
orphan, with one query. The handle must have a C<where()>.

    my $events  = $orm->handle('events')->where({job_key => $job_key})->fields(Test2::Harness::UI::ORM::Table::Event->line_fields($orm));
    my $orphans = Test2::Harness::UI::ORM::Table::Event->orphan_ids($events);
    my @lines   = map { $_->line_data(has_orphan => $orphans->{$_->field('event_id')}) } $events->all;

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
