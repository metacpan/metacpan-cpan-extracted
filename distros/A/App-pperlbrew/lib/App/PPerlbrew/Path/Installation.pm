use strict;
use warnings;

package App::PPerlbrew::Path::Installation;

require App::PPerlbrew::Path;

our @ISA = qw( App::PPerlbrew::Path );

sub name {
    $_[0]->basename;
}

sub bin {
    shift->child(bin => @_);
}

sub man {
    shift->child(man => @_);
}

sub perl {
    shift->bin('perl');
}

sub version_file {
    shift->child('.version');
}

1;

