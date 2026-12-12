package Ceph::Rados::List;

use 5.014002;
use strict;
use warnings;
use Carp;
use Scalar::Util qw/refaddr/;

our @ISA = qw();

# stupid, pointless version mandated by cpan
our $VERSION = '0.24';

# Preloaded methods go here.

my %PID_OF;

sub new {
    my ($class, $io) = @_;
    my $obj = open_ctx($io);
    bless $obj, $class;
    $PID_OF{refaddr $obj} = $$;
    return $obj;
}

sub CLONE_SKIP { 1 }

sub DESTROY {
    my $self = shift;
    local ($., $@, $!, $^E, $?);
    my $pid = delete $PID_OF{refaddr $self} // return;
    $self->close if $pid == $$;
}

# Autoload methods go after =cut, and are processed by the autosplit program.

1;
__END__
# Below is stub documentation for your module. You'd better edit it!

=head1 NAME

Ceph::Rados::List - Perl wrapper to librados list context.

=head1 METHODS

=head2 next()

Wraps C<rados_nobjects_list_next()>.  Returns the next entry (object ID) and increments the list pointer.  Returns undef after the last entry.

=head2 pos()

Wraps C<rados_nobjects_list_get_pg_hash_position()>.  Returns the current list pointer.

=head2 seek(pos)

Wraps C<rados_nobjects_list_seek()>.  Sets the current list pointer.

=head2 close()

Wraps C<rados_nobjects_list_close()>.  Closes the list early.  Called automatically when the object goes out of scope.

=cut
