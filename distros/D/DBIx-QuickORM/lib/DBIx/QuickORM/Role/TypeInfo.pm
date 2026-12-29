package DBIx::QuickORM::Role::TypeInfo;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak/;
use mro();
use Cpanel::JSON::XS();

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::TypeInfo - Add entries to the type map of a dialect or a type.

=head1 DESCRIPTION

Dialects and types each have a C<db_type_map()> method, which returns a map of
column types. This role lets any module add entries to that map.
L<DBIx::QuickORM::Dialect> and L<DBIx::QuickORM::Role::Type> consume it, and
describe the entries of their maps.

=head1 SYNOPSIS

=for highlighter language=perl

    use DBIx::QuickORM::Dialect::MySQL;

    DBIx::QuickORM::Dialect::MySQL->append_type_info(common_map => {text_uuid => 'varchar(36)'});

    my $dialect = DBIx::QuickORM::Dialect->for_name('mysql');
    my $db_type = $dialect->type_info->{common_map}->{text_uuid};    # 'varchar(36)'

=cut

requires qw/db_type_map _type_info_shape _type_info_classes/;

my %APPENDED;          # class => {section => {name => [$value, $caller]} or [@items]}
my $GENERATION = 0;    # Goes up with every append, so an object drops the map it kept

my $JSON = Cpanel::JSON::XS->new->canonical(1)->allow_nonref(1);

=pod

=head1 METHODS

=over 4

=item $class->append_type_info(%sections)

Adds entries to the map of a dialect class or type class, for the whole
process. The sections are those that C<db_type_map()> of the class returns.

    DBIx::QuickORM::Dialect::PostgreSQL->append_type_info(
        db_types   => {geometry => {category => 'geometry', affinity => 'binary'}},
        common_map => {shape => 'geometry'},
    );

    DBIx::QuickORM::Type::UUID->append_type_info(patterns => [qr/_guid\z/]);

B<NOTES:>

=over 4

=item 1.

You can add entries, but not replace them. If the class's own map has an entry of the same name, your entry is ignored without a warning. That can also start to happen when a later version of the class adds the name. To be sure that your entry is used, give it a name of your own, such as C<text_uuid>.

=item 2.

Croaks if an earlier call for the same class gave the entry another value.

=item 3.

What you add to a dialect also applies to its subclasses, so an entry added to
MySQL reaches MariaDB. What you add to a type does not apply to its subclasses.

=item 4.

An ORM reads the maps when it first connects. Entries added later apply to the
ORMs that connect after that.

=back

=item \%map = $dialect->type_info

=item \%map = $type->type_info

Returns a hashref with the class's own entries and the ones added with
C<append_type_info()>. The ORM reads the maps through this method. Do not
change the hashref.

    my $own   = $dialect->db_type_map;    # the dialect's own entries
    my $whole = $dialect->type_info;      # those, and the ones added with append_type_info()

=back

=cut

sub append_type_info {
    my $class = shift;
    my (%add) = @_;
    croak "append_type_info() is a class method" if ref $class;

    my $shape = $class->_type_info_shape;
    my $mine  = $APPENDED{$class} // {};
    my $where = join ' line ' => (caller)[1, 2];

    # Check every entry before adding any, so a refused call leaves nothing behind.
    for my $section (sort keys %add) {
        my $want = $shape->{$section} or croak "append_type_info() got the unknown section '$section'. $class has: " . join(', ' => sort keys %$shape);
        croak "append_type_info() needs " . ($want eq 'HASH' ? 'a hashref' : 'an arrayref') . " for '$section'" unless ref($add{$section}) eq $want;
        next if $want eq 'ARRAY';
        for my $name (sort keys %{$add{$section}}) {
            my ($value, $have) = ($add{$section}->{$name}, $mine->{$section}->{$name});
            croak "append_type_info() got no value for '$name' in '$section'" unless defined $value;
            croak "append_type_info() got a different value for '$name' in '$section' of $class than the one added at $have->[1]" if $have && $JSON->encode($have->[0]) ne $JSON->encode($value);
        }
    }

    for my $section (keys %add) {
        if ($shape->{$section} eq 'ARRAY') { push @{$APPENDED{$class}->{$section}} => @{$add{$section}} }
        else                               { $APPENDED{$class}->{$section}->{$_} //= [$add{$section}->{$_}, $where] for keys %{$add{$section}} }
    }
    $GENERATION++;
    return;
}

sub type_info {
    my $self = shift;

    # A dialect object keeps its map. Its version is part of the key, because for_name() copies objects and gives the
    # copy another version.
    my $key = ref $self ? join('/' => $GENERATION, $self->server_version // '') : undef;
    return $self->{_type_info}->[1] if defined($key) && $self->{_type_info} && $self->{_type_info}->[0] eq $key;

    my $map   = {%{$self->db_type_map}};    # a copy, since a class may return the same hashref each time
    my $shape = $self->_type_info_shape;

    for my $class ($self->_type_info_classes) {
        my $added = $APPENDED{$class} or next;
        for my $section (keys %$added) {
            if ($shape->{$section} eq 'ARRAY') { $map->{$section} = [@{$map->{$section} // []}, @{$added->{$section}}] }
            else {
                $map->{$section} = {(map { $_ => $added->{$section}->{$_}->[0] } keys %{$added->{$section}}), %{$map->{$section} // {}}};
            }
        }
    }
    $self->{_type_info} = [$key, $map] if defined $key;
    return $map;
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
