use strict;
use warnings;

package App::PPerlbrew::Path::Root;

use App::PPerlbrew::Path ();
use App::PPerlbrew::Path::Installations ();

our @ISA = qw( App::PPerlbrew::Path );

sub bin {
    shift->child(bin => @_);
}

sub build {
    shift->child(build => @_);
}

sub dists {
    shift->child(dists => @_);
}

sub etc {
    shift->child(etc => @_);
}

sub perls {
    my ($self, @params) = @_;

    my $return = $self->_child('App::PPerlbrew::Path::Installations', 'perls');
    $return = $return->child(@params) if @params;

    return $return;
}

1;

