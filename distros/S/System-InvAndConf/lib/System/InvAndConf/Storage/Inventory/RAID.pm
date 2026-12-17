package System::InvAndConf::Storage::Inventory::RAID;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Area qw();
use System::InvAndConf::Util qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID - hardware RAID controllers, their volumes, and the disks behind them

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Storage controller drivers to the tool modules under
# System::InvAndConf::Storage::Inventory::RAID that can read them, tried in order.
our %TOOLS = (
	hpsa         => [ 'SSACLI', 'SmartArray' ],
	ciss         => ['SmartArray'],
	megaraid_sas => [ 'StorCLI', 'MegaCli' ],
	mfi          => [ 'MFI',     'StorCLI', 'MegaCli' ],
	mrsas        => [ 'MFI',     'StorCLI', 'MegaCli' ],
	aacraid      => ['Arcconf'],
	aac          => ['Arcconf'],
	smartpqi     => [ 'Arcconf', 'SSACLI', 'SmartArray' ],
	mpt3sas      => ['SASIRCU'],
	mpt2sas      => ['SASIRCU'],
	mps          => ['SASIRCU'],
	mpr          => ['SASIRCU'],
	mpi3mr       => ['StorCLI2'],
	arcmsr       => ['Areca'],
	'3w-9xxx'    => ['TWCLI'],
	'3w-sas'     => ['TWCLI'],
	'3w-xxxx'    => ['TWCLI'],
	twa          => ['TWCLI'],
	tws          => ['TWCLI'],
);

# The fields of each kind of item, so every item has them all, undef
# where the tool does not say.
our @CONTROLLER_FIELDS = qw(model serial firmware status cache_status cache_size battery_status tool);
our @VOLUME_FIELDS     = qw(volume device name level size state status spare cache_policy);
our @DISK_FIELDS       = qw(slot vendor model serial firmware size media interface wwn state status volumes);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID;

    my $raid = System::InvAndConf::Storage::Inventory::RAID->collect;
    # { controllers => [ ... ], volumes => [ ... ], disks => [ ... ] , unread => [], unread_errors => {} }

=head1 DESCRIPTION

Hardware RAID hides its disks from the OS, which only sees the volumes
as disks, so L<System::InvAndConf::Storage::Inventory::BlockDevices> can not list them. This
reads them via the controller's own tool. The storage controllers, from
L<System::InvAndConf::Storage::Inventory::StorageControllers>, are matched to the tools that
can read them by their driver, as in C<%TOOLS>, the first one installed
that can see the controller being used. Controllers no tool handles are
left out, as are those a tool says have no RAID, such as an HBA in IT
mode.

Returns a hash ref of C<controllers>, C<volumes>, and C<disks>, array
refs of hash refs, each empty with no RAID controller. A controller none
of its tools can read, as they are not installed, can not see it, or
fail, is listed in C<unread>, with why in C<unread_errors>, rather than
dying. Returns undef if the storage controllers can not be found.

=head2 controllers

- controller :: Its PCI address, as in L<System::InvAndConf::PCI::Inventory::PCI>.

- name, driver :: As for the storage controller, such as C<host2> and
C<hpsa>, or C<mfi0> and C<mfi>.

- tool :: What it was read with, such as C<cciss_vol_status> or
C<storcli64>.

- model, serial, firmware :: As the tool gives them.

- status :: The controller's status as the tool words it, such as
C<OK> or C<Optimal>.

- cache_status :: The cache's state, C<ok>, C<disabled>, C<failed>,
C<absent>, or C<other>, see L</cache_state>, undef if the tool does not
say.

- cache_size :: In bytes.

- battery_status :: The state of the battery, BBU, or capacitor,
CacheVault, backing the cache, C<ok>, C<degraded>, C<failed>,
C<absent>, or C<other>, see L</battery_state>, undef if the tool does
not say. Not the tool's own words, as those change with each charge
and learn cycle.

- raw :: Hash ref of everything else the tool said of it that does not
change from one read to the next.

=head2 volumes

- controller :: Its controller's PCI address.

- volume :: The volume number on the controller.

- device :: The disk the OS sees it as, such as C<sda> or C<mfid0>, if
known. Where the tool gives the volume's WWN, in C<raw.wwn>, and
C<collected> has C<storage.block_devices>, the block device with that WWN, see
L</fill_wwn_disks>, else as the tool finds it.

- name :: The name it was given, if any.

- level :: The RAID level, such as C<0>, C<1>, C<1+0>, C<5>, C<50>,
C<6>, or C<ADG>.

- size :: In bytes.

- state :: C<optimal>, C<degraded>, C<rebuilding>, C<failed>, or
C<other>.

- status :: The tool's own words for it, such as
C<Interim Recovery Mode>.

- spare :: C<none>, C<designated>, a spare is set aside, or C<active>,
a spare is in use. Where a tool does not say, C<active> if one of its
disks is rebuilding, else C<designated> if the controller has a spare,
else C<none>.

- cache_policy :: C<write_back> or C<write_through>, as in effect, if
the tool says. A volume dropping to C<write_through> on its own is
usually a dead battery. One set to write back, in
C<raw.configured_cache_policy>, that is in write through while its
controller's battery is C<ok>, as while it charges or runs a learn
cycle, is given as C<write_back>, so each charge makes no history.

=head2 disks

- controller :: Its controller's PCI address.

- slot :: Where it is, as the controller's own tools name it, such as
C<1I:1:3>, connector, box, and bay, for a Smart Array, or C<32:0>,
enclosure and slot, for MegaRAID.

- vendor, model, serial, firmware :: As the controller reports them.

- size :: In bytes.

- media :: C<hdd> or C<ssd>.

- interface :: C<sas>, C<sata>, or C<nvme>.

- wwn :: Its WWN, as 16 hex digits.

- state :: C<ok>, C<failed>, C<predictive_failure>, C<rebuilding>,
C<spare>, C<unconfigured>, not in use, C<jbod>, passed through to the
OS, or C<other>.

- status :: The tool's own words for it.

- volumes :: The volume numbers it is part of, comma separated, where
the tool says.

- raw :: Hash ref of the slot's parts, such as C<connector>, C<box>, and
C<bay>, or C<enclosure> and C<slot>, and other things that do not
change.

=head2 Tools

- SSACLI :: L<System::InvAndConf::Storage::Inventory::RAID::SSACLI>, HP and HPE Smart
Array, Gen10 and later SR ones included, via C<ssacli>, C<hpssacli>, or
C<hpacucli>, on Linux.

- SmartArray :: L<System::InvAndConf::Storage::Inventory::RAID::SmartArray>, HP and HPE
Smart Array, via C<cciss_vol_status>, where ssacli is not installed.

- StorCLI :: L<System::InvAndConf::Storage::Inventory::RAID::StorCLI>, Broadcom, LSI, and
Dell PERC MegaRAID, via C<storcli> or C<perccli>.

- MegaCli :: L<System::InvAndConf::Storage::Inventory::RAID::MegaCli>, older MegaRAID, via
C<MegaCli>.

- StorCLI2 :: L<System::InvAndConf::Storage::Inventory::RAID::StorCLI2>, Broadcom's SAS4
and SAS5 MegaRAID and Dell PERC 12 and 13, on C<mpi3mr>, via
C<storcli2>.

- MFI :: L<System::InvAndConf::Storage::Inventory::RAID::MFI>, MegaRAID on FreeBSD, via
C<mfiutil> or C<mrsasutil>.

- Arcconf :: L<System::InvAndConf::Storage::Inventory::RAID::Arcconf>, Adaptec and Microchip
SmartRAID, via C<arcconf>.

- SASIRCU :: L<System::InvAndConf::Storage::Inventory::RAID::SASIRCU>, IR mode volumes on
LSI and Broadcom SAS HBAs, via C<sas3ircu> or C<sas2ircu>.

- Areca :: L<System::InvAndConf::Storage::Inventory::RAID::Areca>, Areca ARC cards, via
C<cli64>.

- TWCLI :: L<System::InvAndConf::Storage::Inventory::RAID::TWCLI>, 3ware cards,
later sold by LSI and Avago, via C<tw_cli>.

A tool is a module under System::InvAndConf::Storage::Inventory::RAID
with a C<query> class method, taking...

- controller :: The storage controller item.

- os :: The OS.

- cache :: A hash ref kept for the whole collect, for tools that read
every controller at once to keep what they read in, under their own
name.

- collected :: The report so far, which may be undef.

It returns...

- undef :: Its tool is not installed, or can not see the controller.

- C<< { none => 1 } >> :: It can tell the controller has no RAID, so it
is left out.

- else :: A hash ref of C<controller>, a hash ref of the controller
fields above it knows, and C<volumes> and C<disks>, array refs of items
as above without C<controller>.

It dies if the tool fails. Adding one is a module and its name in
C<%TOOLS> for each driver it reads.

=head1 METHODS

=head2 collect

Collects the RAID controllers, volumes, and disks. Takes C<os> to read
as another OS, for tests, and C<collected>, the report so far from
L<System::InvAndConf/collect>. From it...

- storage.controllers :: Used if there, rather than finding them again.

- storage.block_devices :: Used to find the disk of volumes with a WWN, see
L</fill_wwn_disks>. Without them, a volume's C<device> is only what the
tool finds.

- pci.devices :: Used by StorCLI2 to tell an HBA from a RAID card, rather than
finding the PCI devices again.

Returns a hash ref of C<controllers>, C<volumes>, and C<disks>, as
above, C<unread>, the sorted PCI addresses of the controllers none of
their tools could read, as they are not installed, can not see the
controller, or failed, and C<unread_errors>, those addresses to why.
What is stored for an unread controller is left alone, see C<partial> of
L<System::InvAndConf/Sections>, so one failing does not lose the rest.
Returns undef if the storage controllers can not be found.

    my $raid = System::InvAndConf::Storage::Inventory::RAID->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os          = $opts{os} // $OSNAME;
	my $controllers = System::InvAndConf::Area::found( $opts{collected}, 'storage.controllers' );
	if ( ref($controllers) ne 'ARRAY' ) {
		require System::InvAndConf::Storage::Inventory::StorageControllers;
		$controllers = System::InvAndConf::Storage::Inventory::StorageControllers->collect( os => $os );
	}
	return undef if ref($controllers) ne 'ARRAY';

	my %raid = ( controllers => [], volumes => [], disks => [], unread => [], unread_errors => {} );
	my %cache;
	foreach my $controller ( @{$controllers} ) {
		my $tools = $TOOLS{ $controller->{driver} // '' };
		next if !defined($tools);
		my $address = $controller->{pci_address};
		# A controller none of its tools could read is listed as unread, so
		# what is stored for it is left alone, and the rest are still read.
		my $found;
		my $error;
		my $queried = eval {
			foreach my $tool ( @{$tools} ) {
				my $module = 'System::InvAndConf::Storage::Inventory::RAID::' . $tool;
				( my $file = $module . '.pm' ) =~ s{::}{/}g;
				require $file;
				$found = $module->query(
					controller => $controller,
					os         => $os,
					cache      => \%cache,
					collected  => $opts{collected}
				);
				last if defined($found);
			} ## end foreach my $tool ( @{$tools} )
			1;
		};
		$error = $EVAL_ERROR || 'died' if !$queried;
		if ( !defined($found) ) {
			push( @{ $raid{unread} }, $address );
			if ( defined($error) ) {
				( $raid{unread_errors}{$address} = $error ) =~ s/\s+\z//;
			} else {
				$raid{unread_errors}{$address} = 'not installed or can not see it: ' . join( ', ', @{$tools} );
			}
			next;
		}
		next if $found->{none};

		my @volumes = map {
			{
				( map { $_ => undef } @VOLUME_FIELDS ),
					raw => {},
					%{$_}, controller => $address
			}
		} @{ $found->{volumes} // [] };
		my @disks = map {
			{
				( map { $_ => undef } @DISK_FIELDS ),
					raw => {},
					%{$_}, controller => $address
			}
		} @{ $found->{disks} // [] };
		fill_spares( \@volumes, \@disks );
		fill_wwn_disks( \@volumes, System::InvAndConf::Area::found( $opts{collected}, 'storage.block_devices' ) );
		my %controller_fields = %{ $found->{controller} // {} };
		$controller_fields{battery_status} = battery_state( $controller_fields{battery_status} );
		$controller_fields{cache_status}   = cache_state( $controller_fields{cache_status} );
		if ( ( $controller_fields{battery_status} // '' ) eq 'ok' ) {
			foreach my $volume (@volumes) {
				next if ( $volume->{cache_policy}                             // '' ) ne 'write_through';
				next if ( ( $volume->{raw} // {} )->{configured_cache_policy} // '' ) ne 'write_back';
				$volume->{cache_policy} = 'write_back';
			}
		}
		push(
			@{ $raid{controllers} },
			{
				( map { $_ => undef } @CONTROLLER_FIELDS ),
				raw => {},
				%controller_fields,
				controller => $address,
				name       => $controller->{name},
				driver     => $controller->{driver},
			}
		);
		push( @{ $raid{volumes} }, @volumes );
		push( @{ $raid{disks} },   @disks );
	} ## end foreach my $controller ( @{$controllers} )

	@{ $raid{controllers} } = sort { $a->{controller} cmp $b->{controller} } @{ $raid{controllers} };
	@{ $raid{volumes} }
		= sort { $a->{controller} cmp $b->{controller} || $a->{volume} <=> $b->{volume} } @{ $raid{volumes} };
	@{ $raid{disks} }
		= sort { $a->{controller} cmp $b->{controller} || $a->{slot} cmp $b->{slot} } @{ $raid{disks} };
	@{ $raid{unread} } = sort( @{ $raid{unread} } );

	return \%raid;
} ## end sub collect

=head1 FUNCTIONS

Shared by the tools.

=head2 pick_controller

For tools that read every controller at once, returns the tool's
number for the controller at a PCI address, the only one if the tool
gives none of them a PCI address, or undef.

- controllers :: Hash ref of the tool's controller numbers to hash refs
with C<pci_address>, undef if the tool did not say.

- pci_address :: The storage controller's.

    pick_controller( { 0 => { pci_address => '0000:03:00.0' } }, '0000:03:00.0' );    # 0

=cut

sub pick_controller {
	my ( $controllers, $pci_address ) = @_;

	my @numbers = sort { $a <=> $b } keys( %{$controllers} );
	foreach my $number (@numbers) {
		my $address = $controllers->{$number}{pci_address};
		return $number if defined($address) && defined($pci_address) && $address eq $pci_address;
	}
	my @addressed = grep { defined( $controllers->{$_}{pci_address} ) } @numbers;
	return $numbers[0] if @numbers == 1 && !@addressed;

	return undef;
} ## end sub pick_controller

=head2 family_position

For tools that number controllers their own way and give no PCI
address, returns where a controller is among those of the drivers
given, in PCI address order, from 0, and how many there are, so the
tool's Nth can be taken as the OS's Nth.

- controller :: The storage controller item.

- collected :: The report so far, whose C<storage.controllers> are
looked through, may be undef, in which case the controller is taken as
the only one.

- drivers :: The drivers the tool reads.

Returns the position and the count.

    my ( $position, $count ) = family_position( $controller, $collected, 'arcmsr' );    # ( 0, 1 )

=cut

sub family_position {
	my ( $controller, $collected, @drivers ) = @_;

	my $controllers = System::InvAndConf::Area::found( $collected, 'storage.controllers' );
	return ( 0, 1 ) if ref($controllers) ne 'ARRAY';
	my %drivers = map { $_ => 1 } @drivers;
	my @addresses
		= sort( map { $_->{pci_address} // '' } grep { $drivers{ $_->{driver} // '' } } @{$controllers} );
	return ( 0, 1 ) if !@addresses;
	foreach my $position ( 0 .. $#addresses ) {
		return ( $position, scalar(@addresses) ) if $addresses[$position] eq ( $controller->{pci_address} // '' );
	}

	return ( 0, 1 );
} ## end sub family_position

=head2 fill_spares

Sets C<spare> on the volumes of one controller the tool left it undef
on, C<active> if one of its disks is rebuilding, else C<designated> if
a disk of the controller is a spare, else C<none>. A spare is taken as
covering every volume, as which are dedicated to which is not kept.

    fill_spares( \@volumes, \@disks );

=cut

sub fill_spares {
	my ( $volumes, $disks ) = @_;

	my $has_spare = grep { ( $_->{state} // '' ) eq 'spare' } @{$disks};
	my %rebuilding;
	foreach my $disk ( @{$disks} ) {
		next if ( $disk->{state} // '' ) ne 'rebuilding';
		$rebuilding{$_} = 1 foreach split( /,/, $disk->{volumes} // '' );
	}
	foreach my $volume ( @{$volumes} ) {
		next if defined( $volume->{spare} );
		$volume->{spare}
			= $rebuilding{ $volume->{volume} // '' } ? 'active'
			: $has_spare                             ? 'designated'
			:                                          'none';
	}

	return;
} ## end sub fill_spares

=head2 battery_state

Turns a battery status as a tool words it into a state that only
changes when the battery does, as charging, learn cycles, and tests
come and go on their own. Takes the worst of comma separated flags, as
mfiutil gives.

- absent :: Missing, not installed, not present, or C<->.

- failed :: Failed, fault, error, or dead.

- ok :: Charging, recharging, discharging, learning, a learn cycle, or
testing, whatever else is said, as in C<Degraded(Charging)>, and OK,
optimal, normal, good, ready, charged, present, and the like.

- degraded :: Degraded, weak, low, high, replace, warning, or timeout.

- other :: Anything else.

Returns undef for undef or nothing.

    battery_state('Learning');                            # 'ok'
    battery_state('learn cycle requested, voltage low');    # 'degraded'

=cut

sub battery_state {
	my ($status) = @_;

	return undef if !defined($status) || $status !~ /\S/;
	my %rank = ( other => 0, ok => 1, absent => 2, degraded => 3, failed => 4 );
	# Flags to states, the first match taken, so charging in
	# "Degraded(Charging)" is ok.
	my @flag_states = (
		[ qr/not\s*(?:installed|present|applicable)|missing|absent|no\s+battery|\A\s*-\s*\z/i, 'absent' ],
		[ qr/fail|fault|error|dead/i,                                                          'failed' ],
		[ qr/charg|learn|test|relearn/i,                                                       'ok' ],
		[ qr/degrad|weak|low|high|replace|warn|timeout/i,                                      'degraded' ],
		[ qr/\A\s*(?:ok|optimal|normal|good|ready|present|operational|full|complete)\b/i,      'ok' ],
	);
	my $worst;
	foreach my $flag ( split( /\s*,\s*/, $status ) ) {
		my ($known) = grep { $flag =~ $_->[0] } @flag_states;
		my $state = defined($known) ? $known->[1] : 'other';
		$worst = $state if !defined($worst) || $rank{$state} > $rank{$worst};
	}

	return $worst;
} ## end sub battery_state

=head2 fill_wwn_disks

Sets C<device> on volumes whose C<raw.wwn> is the WWN of exactly one
block device, as from L<System::InvAndConf::Storage::Inventory::BlockDevices>, whatever the
tool found, as a WWN is surer than a bus and target. WWNs are compared
lower cased, without C<naa.>, C<eui.>, or C<0x>, so the C<lunid> of
C<geom disk list> on FreeBSD and the C<wwid> of sysfs on Linux both
match.

- volumes :: Array ref of volume items.

- block_devices :: Array ref of block device items, may be undef, in
which case nothing is done.

    fill_wwn_disks( \@volumes, $collected->{storage}{block_devices} );

=cut

sub fill_wwn_disks {
	my ( $volumes, $block_devices ) = @_;

	return if ref($block_devices) ne 'ARRAY';
	my %names;
	foreach my $device ( @{$block_devices} ) {
		my $wwn = _wwn_key( $device->{wwn} ) // next;
		push( @{ $names{$wwn} }, $device->{name} );
	}
	foreach my $volume ( @{$volumes} ) {
		my $wwn   = _wwn_key( ( $volume->{raw} // {} )->{wwn} ) // next;
		my $found = $names{$wwn}                                // next;
		$volume->{device} = $found->[0] if @{$found} == 1;
	}

	return;
} ## end sub fill_wwn_disks

=head2 cache_state

Turns a cache status as a tool words it into a state that does not
change while a battery charges.

- absent :: Not present, not installed, or no cache.

- failed :: Failed, error, or bad.

- ok :: Temporarily disabled, as while the battery charges, and OK,
optimal, enabled, good, or on.

- disabled :: Disabled, permanently or by choice, not configured, or
off.

- other :: Anything else.

Returns undef for undef or nothing.

    cache_state('Temporarily Disabled');    # 'ok'
    cache_state('Permanently Disabled');    # 'disabled'

=cut

sub cache_state {
	my ($status) = @_;

	return undef      if !defined($status) || $status !~ /\S/;
	return 'absent'   if $status                      =~ /not\s*(?:present|installed)|no\s+cache|absent|\A\s*-\s*\z/i;
	return 'failed'   if $status                      =~ /fail|error|\bbad\b/i;
	return 'ok'       if $status                      =~ /temporar/i;
	return 'disabled' if $status                      =~ /disabled|not\s+configured|\A\s*off\b/i;
	return 'ok'       if $status                      =~ /\A\s*(?:ok|optimal|enabled|good|on)\b/i;

	return 'other';
} ## end sub cache_state

=head2 volume_state

Turns a volume status into a state, C<optimal> for C<OK> or
C<Optimal>, C<degraded> for degraded or interim recovery, C<rebuilding>
for rebuilding or recovering, C<failed> for failed or offline, else
C<other>.

    volume_state('Interim Recovery Mode');    # 'degraded'

=cut

sub volume_state {
	my ($status) = @_;

	return 'other'      if !defined($status);
	return 'optimal'    if $status =~ /\A\s*(?:ok|optimal)\s*\z/i;
	return 'rebuilding' if $status =~ /rebuild|recover(?:ing|y operation)/i;
	return 'degraded'   if $status =~ /degraded|interim recovery|partially/i;
	return 'failed'     if $status =~ /fail|offline|not available|wrong drive/i;

	return 'other';
} ## end sub volume_state

=head2 disk_state

Turns a disk status into a state, C<ok> for C<OK>, C<Online>, or
C<Optimal>, C<predictive_failure>, C<rebuilding>, C<spare>,
C<unconfigured> for unconfigured good or ready, C<jbod> for JBOD, raw,
or pass through, C<failed> for failed, offline, missing, or
unconfigured bad, else C<other>.

    disk_state('Predictive Failure');    # 'predictive_failure'
    disk_state('Unconfigured(good)');    # 'unconfigured'

=cut

sub disk_state {
	my ($status) = @_;

	return 'other'              if !defined($status);
	return 'ok'                 if $status =~ /\A\s*(?:ok|online|optimal)\s*\z/i;
	return 'predictive_failure' if $status =~ /predict/i;
	return 'failed'             if $status =~ /fail|offline|missing|unconfigured\W*bad/i;
	return 'rebuilding'         if $status =~ /rebuild|copyback/i;
	return 'spare'              if $status =~ /spare/i;
	return 'unconfigured'       if $status =~ /unconfigured|\A\s*ready\s*\z/i;
	return 'jbod'               if $status =~ /jbod|\Araw\b|pass\W*through|\A\s*system\s*\z/i;

	return 'other';
} ## end sub disk_state

=head2 raid_level

Turns a RAID level as a tool words it into the form used here, the
digits, with nested ones as C<1+0>, C<50>, or C<60>. Anything else is
returned as is.

    raid_level('RAID10');    # '1+0'
    raid_level('RAID-5');    # '5'

=cut

sub raid_level {
	my ($level) = @_;

	return undef if !defined($level);
	my $digits = $level;
	$digits                 =~ s/\A\s*raid[\s-]*//i;
	$digits                 =~ s/\s+\z//;
	return '1+0' if $digits =~ /\A(?:10|1\+0)\z/;

	return $digits;
} ## end sub raid_level

=head2 wwn

Returns a WWN as 16 lower case hex digits, from such as
C<5000C50070AE94FC> or C<0x5000c50070ae94fc>, or undef if it is not
one or is all zeros.

    wwn('5000C50070AE94FC');    # '5000c50070ae94fc'

=cut

sub wwn {
	my ($wwn) = @_;

	return undef if !defined($wwn);
	( my $hex = lc($wwn) ) =~ s/\A\s*0x//;
	$hex =~ s/[\s:]//g;
	return undef if $hex !~ /\A[0-9a-f]{16}\z/ || $hex =~ /\A0+\z/;

	return $hex;
} ## end sub wwn

=head2 linux_scsi_disk

Returns the block device of a SCSI device on one of a controller's SCSI
hosts on Linux, such as C<sda>, or undef if there is none.

- controller :: The storage controller item, with C<raw.hosts> or
C<name>.

- channel, target, lun :: Which device, C<lun> being 0 if not given.

MegaRAID shows volumes on channel 2, so volume 0 of C<host0> is
C<0:2:0:0>.

    linux_scsi_disk( $controller, 2, 0 );    # 'sda'

=cut

sub linux_scsi_disk {
	my ( $controller, $channel, $target, $lun ) = @_;

	my @hosts = @{ ( $controller->{raw} // {} )->{hosts} // [] };
	@hosts = ( $controller->{name} ) if !@hosts && defined( $controller->{name} );
	foreach my $host (@hosts) {
		next if !defined($host) || $host !~ /\Ahost([0-9]+)\z/;
		my $address = join( ':', $1, $channel, $target, $lun // 0 );
		my ($block)
			= glob( System::InvAndConf::Util::root_path( '/sys/class/scsi_host/' . $host . '/device' )
				. '/target*/'
				. $address
				. '/block/*' );
		return basename($block) if defined($block);
	} ## end foreach my $host (@hosts)

	return undef;
} ## end sub linux_scsi_disk

=head2 freebsd_cam_disk

Returns the disk at a SCSI address on one of a controller's CAM buses
on FreeBSD, such as C<da0>, or undef if there is none, or
C<camcontrol devlist> fails.

- controller :: The storage controller item, with C<raw.buses>.

- cache :: The collect's cache, the devlist being kept in it as
C<CAM_devlist>.

- sim_bus, target, lun :: Which device, the bus being which of the
controller's own, such as 0 for C<scbus3 on mrsas0 bus 0>, any if
undef, C<lun> being 0 if not given.

RAID drivers on CAM, such as C<mrsas>, C<ciss>, C<twa>, and C<arcmsr>,
show volumes on their first bus at the volume's target ID.

    freebsd_cam_disk( $controller, $cache, 0, 1 );    # 'da1'

=cut

sub freebsd_cam_disk {
	my ( $controller, $cache, $sim_bus, $target, $lun ) = @_;

	return undef if !defined($target);
	require System::InvAndConf::Storage::Inventory::CAM;
	my $devlist = $cache->{CAM_devlist} //= System::InvAndConf::Storage::Inventory::CAM::devlist();
	return undef if ref($devlist) ne 'ARRAY';
	my %buses = map { $_ => 1 } @{ ( $controller->{raw} // {} )->{buses} // [] };
	foreach my $bus ( @{$devlist} ) {
		next if !$buses{ $bus->{bus} };
		next if defined($sim_bus) && ( $bus->{sim_bus} // -1 ) != $sim_bus;
		foreach my $device ( @{ $bus->{devices} } ) {
			next if $device !~ /\A(?:da|ada)[0-9]+\z/;
			my $address = ( $bus->{addresses} // {} )->{$device} // next;
			return $device if $address->{target} == $target && $address->{lun} == ( $lun // 0 );
		}
	}

	return undef;
} ## end sub freebsd_cam_disk

=head2 megaraid_volume_disk

Returns the OS disk of a MegaRAID volume from its target ID, or undef
if it is not found. On Linux, under C<megaraid_sas>, volumes are on
SCSI channel 2, see L</linux_scsi_disk>. On FreeBSD, under C<mrsas>,
they are on the controller's first CAM bus, see L</freebsd_cam_disk>.
Under C<mfi> they are C<mfidN> disks, not found this way.

- controller :: The storage controller item.

- os :: C<linux> or C<freebsd>.

- cache :: The collect's cache.

- target :: The volume's target ID.

    megaraid_volume_disk( $controller, 'freebsd', $cache, 0 );    # 'da0'

=cut

sub megaraid_volume_disk {
	my ( $controller, $os, $cache, $target ) = @_;

	return undef if !defined($target);
	if ( ( $os // '' ) eq 'linux' ) {
		return linux_scsi_disk( $controller, 2 + int( $target / 128 ), $target % 128 );
	}
	return freebsd_cam_disk( $controller, $cache, 0, $target ) if ( $controller->{driver} // '' ) eq 'mrsas';

	return undef;
} ## end sub megaraid_volume_disk

=head2 command_output

Runs a tool and returns its output, whatever it exits with, as these
tools exit non-zero when something is degraded. Dies if it gives
nothing.

    my $output = command_output( 'storcli64', '/call', 'show', 'all', 'J' );

=cut

sub command_output {
	my ( $command, @args ) = @_;

	my ($output) = System::InvAndConf::Util::run_command_status( $command, @args );
	die( join( ' ', $command, @args ) . " gave nothing\n" ) if !defined($output) || $output !~ /\S/;

	return $output;
}

=head2 find_tool

Returns the first of the commands given that is installed, in the path
or as an absolute path, or undef if none are.

    find_tool( 'storcli64', 'storcli', '/opt/MegaRAID/storcli/storcli64' );

=cut

sub find_tool {
	my (@commands) = @_;

	foreach my $command (@commands) {
		if ( $command =~ m{\A/} ) {
			return $command if -x System::InvAndConf::Util::root_path($command);
			next;
		}
		my $path = System::InvAndConf::Util::find_in_path($command);
		return $path if defined($path);
	}

	return undef;
} ## end sub find_tool

# _wwn_key
#
# Turns a WWN as an OS or tool gives it into the form compared, lower
# case hex with no prefix.
#
# Args...
#   - wwn :: Such as 'naa.6c81f660d4c18000...' or '0x5000C500...'.
#
# Returns the hex, or undef if there is none or it is all zeros.
#
# Example...
#   _wwn_key('naa.6C81F660D4C18000');    # '6c81f660d4c18000'
sub _wwn_key {
	my ($wwn) = @_;

	return undef if !defined($wwn);
	( my $key = lc($wwn) ) =~ s/\A\s*(?:naa\.|eui\.|0x)//;
	$key =~ s/[\s:-]//g;
	return undef if $key !~ /\A[0-9a-f]{8,}\z/ || $key =~ /\A0+\z/;

	return $key;
} ## end sub _wwn_key

1;
