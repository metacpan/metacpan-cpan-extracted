# Shared by the tests. Reads fixtures and builds fake roots.
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Path     qw(make_path);
use File::Slurp    qw(read_file write_file);
use File::Temp     qw(tempdir);
use FindBin        qw($Bin);

# fixture
#
# Reads a file from t/data.
#
# Args...
#   - name :: The path under t/data, such as 'ntpq-pn.txt'.
#
# Returns the text.
#
# Example...
#   my $text = fixture('ntpq-pn.txt');
sub fixture {
	my ($name) = @_;

	return scalar( read_file( $Bin . '/../data/' . $name ) );
}

# fake_root
#
# Makes a temp dir holding the files given, for $System::InvAndConf::Util::ROOT.
#
# Args...
#   - files :: Hash ref of paths in the root, such as '/etc/ntp.conf', to
#     their text.
#
# Returns the dir.
#
# Example...
#   my $root = fake_root( { '/etc/ntp.conf' => fixture('ntp.conf') } );
sub fake_root {
	my ($files) = @_;

	my $root = tempdir( CLEANUP => 1 );
	foreach my $path ( keys( %{$files} ) ) {
		make_path( dirname( $root . $path ) );
		write_file( $root . $path, $files->{$path} );
	}

	return $root;
} ## end sub fake_root

1;
