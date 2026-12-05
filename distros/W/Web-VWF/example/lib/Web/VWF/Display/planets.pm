package Web::VWF::Display::planets;

# Display the planets page: a small flat file shown as a table.  This is for a
# list too small to need a database driver of its own, unlike the states page.

use strict;
use warnings;

use version; our $VERSION = version->declare('0.005.0');

use Web::VWF::Display;
use Web::VWF::Display::table;

our @ISA = ('Web::VWF::Display');

sub html {
	my $self = shift;

	# The site's configuration is passed in, so that the file is looked for in
	# this site's databases/ and no configuration is read a second time
	my $table = Web::VWF::Display::table->new(
		config => $self->{config},
		info => $self->{_info},
		table => 'planets.txt',
	);

	return $self->SUPER::html(planets => $table->fetch());
}

1;

=encoding utf8

=head1 NAME

Web::VWF::Display::planets - The example site's page of planets

=head1 VERSION

Version 0.005.0

=head1 DESCRIPTION

Shows every row of F<databases/planets.txt>, read with
L<Web::VWF::Display::table>, in F<planets.tmpl>.  Reached as C<?page=planets>.
The site's C<root_dir> says where F<databases/> is.

=head1 METHODS

=head2 html

Takes no arguments of its own.  Dies when the file cannot be read.

=head3 API SPECIFICATION

=head4 INPUT

	{}

=head4 OUTPUT

	{ type => 'string' }

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
