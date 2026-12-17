package System::InvAndConf::TLS;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::TLS - TLS certificates on disk

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	certificates => {
		path   => 'tls.certificates',
		find   => [qw(sha256 common_name serial sans)],
		fields => {
			path                => 'text',
			sources             => 'text',
			error               => 'text',
			subject             => 'text',
			common_name         => 'text',
			sans                => 'list_exact',
			issuer              => 'text',
			serial              => 'text',
			not_before          => 'text',
			not_after           => 'text',
			key_type            => 'text',
			key_bits            => 'bigint',
			signature_algorithm => 'text',
			sha256              => 'hex',
			self_signed         => 'boolean',
			ca                  => 'boolean',
			chain               => 'bigint',
		},
		key => ['path'],
		max => 1024,
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = ( { key => 'certificates', module => 'System::InvAndConf::TLS::Inventory::Certificates' }, );

=head1 SYNOPSIS

    use System::InvAndConf::TLS;

    my $tls = System::InvAndConf::TLS->collect;
    # { certificates => [ ... ] }

=head1 DESCRIPTION

The entry point of the TLS area, C<tls> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>.

The parts are...

- certificates :: L<System::InvAndConf::TLS::Inventory::Certificates>,
the certificates ACME clients keep and services are set up to use.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Takes the
options of L<System::InvAndConf::Area/collect_parts>, such as C<want>
and C<os>, and options for a part under its key...

- certificates :: C<paths>, globs of more certificates to read. See
L<System::InvAndConf::TLS::Inventory::Certificates/collect>.

A part that could not be collected is left out and its path put in
C<skipped> of C<collected>, if given.

    my $tls = System::InvAndConf::TLS->collect( certificates => { paths => ['/srv/certs/*.pem'] } );

=cut

1;
