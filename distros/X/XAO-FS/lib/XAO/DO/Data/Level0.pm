=head1 NAME

XAO::DO::Data::Level0

=head1 SYNOPSIS

None

=head1 DESCRIPTION

=cut

###############################################################################
package XAO::DO::Data::Level0;
use strict;
use XAO::Objects;

use vars qw(@ISA);
@ISA=XAO::Objects->load(objname => 'FS::Hash');

use vars qw($VERSION);
$VERSION='1.001';

###############################################################################
1;
__END__

=head1 AUTHOR
