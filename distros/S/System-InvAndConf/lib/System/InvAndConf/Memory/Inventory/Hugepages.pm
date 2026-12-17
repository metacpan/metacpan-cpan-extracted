package System::InvAndConf::Memory::Inventory::Hugepages;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Memory::Inventory::Hugepages - hugepages set aside, per page size

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Memory::Inventory::Hugepages;

    my $hugepages = System::InvAndConf::Memory::Inventory::Hugepages->collect;
    # [ { size => 2097152, total => 512, free => 512, reserved => 0, surplus => 0 },
    #   { size => 1073741824, total => 0, free => 0, reserved => 0, surplus => 0 } ]

=head1 DESCRIPTION

The hugepages the kernel has set aside, as C<memory.hugepages> of the
report, from C</sys/kernel/mm/hugepages/hugepages-NkB> on Linux. For
telling hosts meant for databases or VMs apart from those that were
never set up for them.

FreeBSD uses superpages without being asked, so has nothing set aside,
and gives undef, the part being skipped.

=head1 METHODS

=head2 collect

Returns an array ref, one for each page size the kernel offers, sorted
by size, each a hash ref of...

- size :: The page size in bytes.

- total :: Pages set aside, C<nr_hugepages>.

- free :: Pages not in use, C<free_hugepages>.

- reserved :: Pages promised but not yet used, C<resv_hugepages>.

- surplus :: Pages over C<total>, from overcommit, C<surplus_hugepages>.

A count that can not be read is undef. Empty without hugepages. Returns
undef on OSes other than Linux, as it is only of Linux. Takes C<os>, as
C<$OSNAME>, to read as another OS, for tests.

    my $hugepages = System::InvAndConf::Memory::Inventory::Hugepages->collect( os => 'linux' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	return undef if $os ne 'linux';

	# report key to the file holding it
	my %files = (
		total    => 'nr_hugepages',
		free     => 'free_hugepages',
		reserved => 'resv_hugepages',
		surplus  => 'surplus_hugepages',
	);
	my @sizes;
	foreach my $dir ( glob( System::InvAndConf::Util::root_path('/sys/kernel/mm/hugepages/hugepages-*') ) ) {
		next if basename($dir) !~ /\Ahugepages-([0-9]+)kB\z/;
		my $size_kb = $1;
		my %size    = ( size => $size_kb * 1024 );
		foreach my $key ( keys(%files) ) {
			my $count = System::InvAndConf::Util::read_text( $dir . '/' . $files{$key} );
			if ( defined($count) && $count =~ /\A[0-9]+\z/ ) {
				$size{$key} = $count + 0;
			} else {
				$size{$key} = undef;
			}
		}
		push( @sizes, \%size );
	} ## end foreach my $dir ( glob( System::InvAndConf::Util::root_path...))

	return [ sort { $a->{size} <=> $b->{size} } @sizes ];
} ## end sub collect

1;
