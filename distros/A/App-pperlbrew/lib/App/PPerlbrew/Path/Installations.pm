use strict;
use warnings;

package App::PPerlbrew::Path::Installations;

require App::PPerlbrew::Path;
require App::PPerlbrew::Path::Installation;

our @ISA = qw( App::PPerlbrew::Path );

sub child {
    my ($self, @params) = @_;

    my $return = $self;
    $return = $return->_child('App::PPerlbrew::Path::Installation' => shift @params) if @params;
    $return = $return->child(@params) if @params;

    $return;
}

sub children {
    shift->_children('App::PPerlbrew::Path::Installation' => @_);
}

sub list {
    shift->children;
}

1;

