package System::InvAndConf::Memory::Inventory::Memory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::DMIDecode qw();

=head1 NAME

System::InvAndConf::Memory::Inventory::Memory - memory modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Memory::Inventory::Memory;

    my $modules = System::InvAndConf::Memory::Inventory::Memory->collect;

=head1 DESCRIPTION

Collects an array ref of the installed memory modules, DIMMs, as hash
refs, leaving out empty slots. Returns undef without dmidecode, as
there is nothing else to go by, so a caller can tell none from not
knowing. dmidecode needs root.

- locator :: The slot, such as C<ChannelA-DIMM0>.

- bank_locator :: Such as C<BANK 0>.

- size :: In bytes.

- type :: Such as C<DDR4>.

- speed :: In MT/s.

- manufacturer, part_number, serial :: As the module reports them.

- form_factor :: Such as C<DIMM> or C<SODIMM>.

- raw :: Hash ref of C<configured_speed>, C<rank>, C<total_width>, and
C<data_width>, as dmidecode gives them.

The same on Linux and FreeBSD, as dmidecode is, so it has no backends.

=head1 METHODS

=head2 collect

Returns an array ref of the memory modules, see L</DESCRIPTION>, or
undef without dmidecode, or if it fails.

    my $modules = System::InvAndConf::Memory::Inventory::Memory->collect;

=cut

sub collect {
	my $structures = System::InvAndConf::DMIDecode::run(17);
	return undef if !defined($structures);

	return System::InvAndConf::DMIDecode::memory_modules($structures);
}

1;
