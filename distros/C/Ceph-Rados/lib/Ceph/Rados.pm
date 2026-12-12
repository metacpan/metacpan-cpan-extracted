package Ceph::Rados;

use 5.014002;
use strict;
use warnings;

use AutoLoader;
use Carp;
use Exporter 'import';
use Scalar::Util qw/refaddr/;
use Ceph::Rados::IO;

our $VERSION = '0.24';

# Do we have C symbols in a Ceph::Rados::Constants::C::Symbols module?
my $_symbols_present;
# Check for (and note) the existence of the C constants module.
BEGIN {
    eval "require Ceph::Rados::Constants::C::Symbols";
    $_symbols_present = 1 unless $@;
    eval "require Ceph::Rados::Constants::C::ForwardDecls";
}

sub AUTOLOAD {
    # This AUTOLOAD is used to 'autoload' constants from the constant()
    # XS function.
    my $constname;
    our $AUTOLOAD;
    ($constname = $AUTOLOAD) =~ s/.*:://;
    croak "&Ceph::Rados::constant not defined" if $constname eq 'constant';
    my ($error, $val) = constant($constname);
    if ($error) {
        croak $error unless @_ and eval { $_[0]->isa(__PACKAGE__) };
        croak sprintf q{Can't locate object method "%s" via package "%s"},
            $constname, ref $_[0] || $_[0];
    }
    {
        no strict 'refs';
	    *$AUTOLOAD = defined prototype $AUTOLOAD ? sub () { $val } : sub { $val };
    }
    goto &$AUTOLOAD;
}

require XSLoader;
XSLoader::load('Ceph::Rados', $VERSION);

# Bring in the whole lot of C constants that are available. Your mileage
# of course, may vary, e.g. alternatively do this via @EXPORT_OK.
our @EXPORT = (
    # any other symbols you are exporting, plus:
    $_symbols_present ? @Ceph::Rados::Constants::C::Symbols::ALL
        : (),
);

# Preloaded methods go here.

my %PID_OF;

sub new {
    my ($class, $id, %args) = @_;
    my $obj = create($id);
    bless $obj, $class;
    $PID_OF{refaddr $obj} = $$;

    while( my ($key, $value) = each %args ) {
        my $method = "set_${key}";
        if( $obj->can($method) ) {
            $obj->$method($value);
        } else {
            Carp::carp "Invalid setting '$key'";
        }
    }
    return $obj;
}

sub io {
    my ($self, $pool_name) = @_;
    croak "usage: ->io(pool_name)" unless defined $pool_name;
    Ceph::Rados::IO->new($self, $pool_name);
}

sub CLONE_SKIP { 1 }

sub DESTROY {
    my $self = shift;
    local ($., $@, $!, $^E, $?);
    my $pid = delete $PID_OF{refaddr $self} // return;
    # librados handles are unusable in forked children
    $self->shutdown if $pid == $$;
}

# Autoload methods go after =cut, and are processed by the autosplit program.

1;
__END__
# Below is stub documentation for your module. You'd better edit it!

=head1 NAME

Ceph::Rados - Perl wrapper to librados.

=head1 SYNOPSIS

  use Ceph::Rados;

  my $cluster = Ceph::Rados->new('admin');
  $cluster->set_config_file;
  $cluster->set_config_option( keyring => '/etc/ceph/ceph.client.admin.keyring');
  $cluster->connect;

  my $io = $cluster->io('testing_pool');
  $io->write('greeting', 'hello');
  my $stored_data = $io->read('greeting',10);
  my ($len, $mtime) = $io->stat('greeting');
  $io->remove('greeting');

  my $list = $io->list;
  while (defined(my $entry = $list->next)) {
      print "Found $entry\n";
  }

=head1 DESCRIPTION

This module provides a very limited subset of the librados API,
currently just read/write/stat and lists.

If no length is passed to the read() call, the object is first stat'd
to determine the correct read length.

=head1 EXPORT

The librados constants found by L<C::Scan::Constants> at build time, if it was installed.

=head1 METHODS

=head2 new(id)

Wraps C<rados_create()>.  Returns a cluster handle for the client with the supplied ID.  Without an ID, the librados default is used.

=head2 set_config_file()

Wraps C<rados_conf_read_file()>.  If not passed a path, the following locations are tried, in order:

=over 4

=item C<$ENV{CEPH_CONF}>

=item /etc/ceph/ceph.conf

=item ~/.ceph/config

=item ./ceph.conf

=back

=head2 set_config_option()

Wraps C<rados_conf_set()>.  Typically used to set the keyring.

=head2 connect()

Wraps C<rados_connect()>.  Connects to the rados cluster, using the config provided.

=head2 io()

Wraps C<rados_ioctx_create()>.  Opens an IO context to the specified pool.
Returns a L<Ceph::Rados::IO> object.

=head2 shutdown()

Wraps C<rados_shutdown()>.  Disconnects from the cluster.  Called automatically when the object goes out of scope.  IO contexts and lists opened from the cluster croak if used afterwards.

=head1 THREADS AND FORKS

Objects created by this module are not cloned into new threads, and forked children do not release them on exit.  Each thread or child process should create its own.

=head1 SEE ALSO

librados documentation - L<http://docs.ceph.com/docs/master/rados/api/librados/>

=head1 AUTHOR

Alex Bowley, E<lt>alex@openimp.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2014-2017 by Alex Bowley.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.14.2 or,
at your option, any later version of Perl 5 you may have available.

=cut
