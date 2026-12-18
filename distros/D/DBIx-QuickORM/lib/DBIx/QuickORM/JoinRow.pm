package DBIx::QuickORM::JoinRow;
use strict;
use warnings;

our $VERSION = '0.000039';

use Carp qw/croak/;

use Object::HashBase qw{
    +aliases
    +rows
    <data
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::JoinRow - One row of a join: its component rows and raw data.

=head1 DESCRIPTION

A join handle returns rows of this class. A join row holds one row per joined
table, each built with that table's row class, and the fetched values. Write through the
component rows, since a join row has no write methods.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $jrow = $orm->handle('posts')->join('users')->one;

    my $post  = $jrow->row('posts');
    my $name  = $jrow->row('users')->field('name');
    my @names = $jrow->aliases;                    # ('posts', 'users')
    my $title = $jrow->data->{'posts.title'};

    $post->update({views => 1});

For more details see L<DBIx::QuickORM::Manual::Joins>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item \%data = $jrow->data

Returns a hashref of every value fetched by the join.

B<NOTES:>

=over 4

=item 1.

The keys are C<component.field>, and the values are as the database returned them.

=back

=back

=cut

sub init {
    my $self = shift;
    croak "'aliases' must be an arrayref" unless ref($self->{+ALIASES}) eq 'ARRAY';
    croak "'rows' must be a hashref"      unless ref($self->{+ROWS}) eq 'HASH';
    croak "'data' must be a hashref"      unless ref($self->{+DATA}) eq 'HASH';
}

=pod

=over 4

=item @names = $jrow->aliases

Returns the component names, in join order.

    my @names = $jrow->aliases;    # ('posts', 'users')

=back

=cut

sub aliases { @{$_[0]->{+ALIASES}} }

=pod

=over 4

=item $row = $jrow->row($name)

Returns the row of one component. Returns undef if a left join matched nothing for it.

B<Arguments:>

=over 4

=item 1.

$name - Required: A component name, as C<aliases()> lists them.

=back

    my @rows  = $orm->handle('users')->left_join('posts')->all;
    my @quiet = grep { !defined $_->row('posts') } @rows;    # users with no posts

B<NOTES:>

=over 4

=item 1.

Croaks if the name is not a component.

=back

=back

=cut

sub row {
    my $self = shift;
    my ($name) = @_;
    croak "The join has no component named '" . ($name // 'undef') . "'" unless defined($name) && grep { $_ eq $name } @{$self->{+ALIASES}};
    return $self->{+ROWS}->{$name};
}

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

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
