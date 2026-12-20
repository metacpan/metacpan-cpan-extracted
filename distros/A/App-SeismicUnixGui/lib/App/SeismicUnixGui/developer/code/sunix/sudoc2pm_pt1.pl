=head1 DOCUMENTATION

=head2 SYNOPSIS

PROGRAM NAME:  sudoc2pm_pt1.pm							

 AUTHOR: Juan Lorenzo
 DATE:   Jan 25 2018 
 DESCRIPTION: generate (1) package for sunix module
 			  and (2) configuration file for the same sunix module
 Version: 1.1.2
 1.1 May 2021: updated file searches in directories

=head2 USE

Build new files: ~/configs/"program_group_name"/"module".config
                 ~/sunix/"program_group_name"/"module".pm and 
                 ~specs/"program_group_name"/"module"_spec
 and modify old files: 
                 ~/misc/L_SU_global_constants.pm

=head3 NOTES
ramp

0. make sure that the documentation
exists for the program in the 
"Stripped"  directory
Even if you do, make sure that at least
one parameter exists e.g. "opt=null"

1. Modify "nameNcategory.txt" (in current folder) 
with the correct base
file name and number
e.g. susynlv 7

Example file contents for nameNcategory.txt:
Which group number do you want to use to create
for *.pm, *.config, and *_spec.pm files ?

e.g., for transforms use:
$sunix_category_index = 14

3. The current script automatically defines the program (ONLY in one
location) within the developer category hash in
~misc/L_SU_global_constants.pm, in alphabetical order within its category.
e.g., _suhilb     => $developer_sunix_categories[14]
A backup is made before changing the file. Existing entries are not duplicated.

4. Also, define program in two locations within
~misc/L_SU_path for hash and the colon definitions

5. Run the current script: sudoc2pm_pt1.pl
N.B., You may have to run this program from within
its directory e.g.
, ~/usr/local/pl/App-SeismicUnixGui/lib/App/SeismicUnixGui/developer/code/sunix
This program generates "module".pm, "module".config, and "module"_spec.pm

6. After running this script (sudoc2pm_pt1.pl)
and before running sudoc2pm_pt2.pl:
modify "module".config file , as needed

7. Go to ~/usr/local/pl/App-SeismicUnixGui/lib/App/SeismicUnixGui/developer/code/sunix
A "program_name"_changes.txt file may be needed to set up needed directory
bindings in the spec file, but it is not always necessary. 
The current step will prepare the *_spec.pm file
with the correct bindings for the screen
parameters.

Now, run sudoc2pm_pt2.pl


=head4 Examples:

perl sudoc2pm_pt1.pl

=head3 NOTES

 Program group array and the directory names:

$developer_sunix_categories[0]  = 'data';
$developer_sunix_categories[1]  = 'datum';
$developer_sunix_categories[2]  = 'plot';
$developer_sunix_categories[3]  = 'filter';
$developer_sunix_categories[4]  = 'header';
$developer_sunix_categories[5]  = 'inversion';
$developer_sunix_categories[6]  = 'migration';
$developer_sunix_categories[7]  = 'model';
$developer_sunix_categories[8]  = 'NMO_Vel_Stk';
$developer_sunix_categories[9]  = 'par';
$developer_sunix_categories[10] = 'picks';
$developer_sunix_categories[11] = 'shapeNcut';
$developer_sunix_categories[12] = 'shell';
$developer_sunix_categories[13] = 'statsMath';
$developer_sunix_categories[14] = 'transform';
$developer_sunix_categories[15] = 'well';
$developer_sunix_categories[16] = 'unix';
$developer_sunix_categories[17] = '';
	
=head2 CHANGES and their DATES
V1.1.1 Jan 2 2026 Improved comments
V1.1.2 Dec 17 2026 Automatically add the selected program to the
       developer category hash in misc/L_SU_global_constants.pm.
       Alphabetize only the selected category when adding an entry.
       Avoid duplicates and conflicting categories. Save a backup.
       Locate the constants file relative to this script and restart
       once after an update so that the modified constants can be loaded.

=cut

use Moose;
our $VERSION = '1.1.2';

use FindBin qw($RealBin);
use File::Spec;
use File::Copy qw(copy);
use File::Temp qw(tempfile);
use File::Basename qw(dirname);

use aliased 'App::SeismicUnixGui::developer::code::sunix::sudoc';
use aliased 'App::SeismicUnixGui::developer::code::sunix::sunix_package';
use aliased 'App::SeismicUnixGui::developer::code::sunix::prog_doc2pm';
use aliased 'App::SeismicUnixGui::developer::code::sunix::sudoc2pm_nameNcategory';

my $sudoc                   = sudoc->new();
my $sunix_package           = sunix_package->new();
my $prog_doc2pm             = prog_doc2pm->new();
my $sudoc2pm_nameNcategory  = sudoc2pm_nameNcategory->new();

my ( @file_in, @pm_file_out );
my (@config_file_out);
my (@spec_file_out);
my (@path_out);
my ($i);
my @file;
my @package_path_out4configs;
my @package_path_out4developer;
my @package_path_out4specs;
my @package_path_out4sunix;

my $sudoc2pm = {
	_names         => '',
	_values        => '',
	_line_contents => '',
};

=head2 TBD

psgraph thru psmovie

=cut

my $selected_program_name = $sudoc2pm_nameNcategory->get_selected_program_name();
my $sunix_category_index = $sudoc2pm_nameNcategory->get_category_index();

print("sudoc2pm_pt1,selected_program_name=$selected_program_name\n");
print("sudoc2pm_pt1,sunix_category_number=$sunix_category_index\n");

$selected_program_name =~ s/\ //g;

# Update the source-tree constants before generating the new files.
my $global_constants_file = File::Spec->catfile(
    $RealBin, '..', '..', '..', 'misc', 'L_SU_global_constants.pm'
);

my $updated = update_global_constants(
    $global_constants_file, $selected_program_name, $sunix_category_index
);

# The imported packages may have loaded the old constants already.
# Restart only after a change; the next run finds the existing entry.
if ($updated) {
    exec $^X, $0, @ARGV or die "Cannot restart $0: $!\n";
}

$prog_doc2pm->set_group_directory($sunix_category_index);

=head2 private values

=cut

my $path_in            = $prog_doc2pm->get_path_in();
my $list_length        = $prog_doc2pm->get_list_length();
my $path_out4configs   = $prog_doc2pm->get_path_out4configs();
my $path_out4developer = $prog_doc2pm->get_path_out4developer();
my $path_out4specs     = $prog_doc2pm->get_path_out4specs();
my $path_out4sunix     = $prog_doc2pm->get_path_out4sunix();
my @long_file_name     = @{ $prog_doc2pm->get_list_aref() };

#print("sudoc2pm_pt1.pl,long_file_name: @long_file_name\n");
#print("sudoc2pm_pt1.pl,path_out: $path_out4developer\n");
#print("sudoc2pm_pt1.pl,list_length: $list_length\n");

my @program_name = @{ $prog_doc2pm->get_program_aref() };
my $package_name;

for ( my $i = 0 ; $i < $list_length ; $i++ ) {

#    print("sudoc2pm_pt1.pl,program_name, num=$i, program_name=$program_name[$i]\n");

	$package_name       = $program_name[$i];
	$pm_file_out[0]     = $package_name . '.pm';
	$config_file_out[0] = $package_name . '.config';
	$spec_file_out[0]   = $package_name . '_spec.pm';

#print("sudoc2pm_pt1.pl,program_name, selected_program_name=$selected_program_name \n");
#print("sudoc2pm_pt1.pl, package_name =$package_name \n");

	if ( $selected_program_name eq $package_name ) {

		print("sudoc2pm_pt1.pl, I am in group=$sunix_category_index \n");
		#		print("sudoc2pm_pt1.pl, I am working on package =$package_name \n");
		#		print("sudoc2pm_pt1.pl, writing $pm_file_out[0] in scratch\n");
		#		print("sudoc2pm_pt1.pl, writing $config_file_out[0] in scratch\\n");
		#		print("sudoc2pm_pt1.pl, writing $spec_file_out[0]in scratch\ \n");

=head2 Read in sunix documentaion
=cut

		my $file = $long_file_name[$i];
		$sudoc->set_file_in_sref( \$file );
		$sudoc->set_perl_path_in($path_in);
		$sudoc->whole();
		my $whole_aref = $sudoc->get_whole();

		my $ans = scalar @$whole_aref;

		 print("sudoc2pm_pt1.pl,num_lines= $ans\n");
		 for (my $i=0; $i <$ans; $i++) {
		 	print("sudoc2pm_pt1.pl,All sunix documentation @{$whole_aref}[$i]\n");
		 }

		$sudoc2pm->{_line_contents} = $sudoc->lines_with('=');
		my $sudoc_namVal = $sudoc->parameters( $sudoc2pm->{_line_contents} );
		my $length       = scalar @{ $sudoc_namVal->{_names} };

		print("sudoc2pm_pt1.pl, num names count = $length\n");

#		for ( my $i = 0 ; $i < $length ; $i++ ) {
#			print(
#				"\n3. sudoc2pm,_names = _values,
#			     				 line#$i @{$sudoc_namVal->{_names}}[$i] = "
#			);
#			print("@{$sudoc_namVal->{_values}}[$i]\n");
#		}

		$package_path_out4configs[0]   = $path_out4configs;
		$package_path_out4developer[0] = $path_out4developer;
		$package_path_out4specs[0]     = $path_out4specs;
		$package_path_out4sunix[0]     = $path_out4sunix;

		$sunix_package->set_file_out( \@pm_file_out );
		$sunix_package->set_path_out4configs( \@package_path_out4configs );

		#		$sunix_package->set_path_out4developer( \@package_path_out4developer );
#	print(
#"sudoc2pm_pt1,path_out4specs is $sunix_package->{@package_path_out4specs}\n"
#	);		


		$sunix_package->set_path_out4specs( \@package_path_out4specs );
		$sunix_package->set_path_out4sunix( \@package_path_out4sunix );
		$sunix_package->set_config_file_out( \@config_file_out );
		$sunix_package->set_spec_file_out( \@spec_file_out );
		my @package_name_array;
		$package_name_array[0] = $package_name;
		$sunix_package->set_package_name( \@package_name_array );
		$sunix_package->set_param_names( $sudoc_namVal->{_names} );
		$sunix_package->set_param_values( $sudoc_namVal->{_values} );
		$sunix_package->set_sudoc_aref($whole_aref);
		$sunix_package->write_pm();
		$sunix_package->write_config();
		$sunix_package->write_spec();
	}
}    # for a selected program name in the group

=head2 sub update_global_constants

Add the selected program to the developer category hash.
Return 1 if the file was changed, or 0 if the entry already exists.

=cut

sub update_global_constants {

    my ($file, $program, $category) = @_;

    die "Invalid program name\n"
        unless defined $program && $program =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
    die "Invalid category number\n"
        unless defined $category && $category =~ /\A(?:0|[1-9][0-9]*)\z/;

    open my $in, '<', $file or die "Cannot read $file: $!\n";
    my @lines = <$in>;
    close $in or die "Cannot close $file: $!\n";

    # Use the category definitions in the actual constants file.
    my $valid_category = 0;
    my ($hash_start, $hash_end);

    for (my $i = 0; $i < scalar @lines; $i++) {
        if ($lines[$i] =~ /^\s*\$developer_sunix_categories\[$category\]\s*=\s*'[^']+'\s*;/) {
            $valid_category = 1;
        }
        if ($lines[$i] =~ /^\s*my \$developer_sunix_category_h\s*=\s*\{\s*$/) {
            die "More than one developer category hash in $file\n"
                if defined $hash_start;
            $hash_start = $i;
        }
        if (defined $hash_start && !defined $hash_end &&
            $lines[$i] =~ /^\s*\};\s*$/) {
            $hash_end = $i;
        }
    }

    die "Category $category has no directory defined in $file\n"
        unless $valid_category;
    die "Cannot locate the developer category hash in $file\n"
        unless defined $hash_start && defined $hash_end;

    # Locate all entries belonging to the requested category.
    my @category_indices;
    my @category_names;
    my %category_lines;
    my $entry_exists = 0;
    my $indent = "\t\t";
    my $width = 0;

    for (my $i = $hash_start + 1; $i < $hash_end; $i++) {
        next if $lines[$i] =~ /^\s*(?:#.*)?$/;

        # Read the name, category number and original spacing.
        die "Unexpected entry in category hash at line " . ($i + 1) . "\n"
            unless $lines[$i] =~ /^(\h*)_([A-Za-z0-9_]+)(\h*)=>\h*\$developer_sunix_categories\[([0-9]+)\]\h*,\h*(?:#.*)?\r?\n?$/;
        my ($spacing, $name, $padding, $number) = ($1, $2, $3, $4);

        if ($name eq $program) {
            die "$program already belongs to category $number, not $category\n"
                if $number != $category;
            die "Duplicate entry for $program in $file\n" if $entry_exists;
            $entry_exists = 1;
        }

        if ($number == $category) {
            die "Duplicate entry for $name in $file\n"
                if exists $category_lines{$name};
            push @category_indices, $i;
            push @category_names, $name;
            $category_lines{$name} = $lines[$i];
            $indent = $spacing;
            my $entry_width = length($name) + 1 + length($padding);
            $width = $entry_width if $entry_width > $width;
        }
    }

    if ($entry_exists) {
        print "sudoc2pm_pt1.pl, $program already belongs to category $category\n";
        return 0;
    }

    # Keep the existing alignment and use alphabetical (case-insensitive) order.
    $width = length($program) + 2 if $width < length($program) + 2;
    my $newline = $lines[$hash_start] =~ /\r\n$/ ? "\r\n" : "\n";
    my $new_line = sprintf('%s%-*s=> $developer_sunix_categories[%d],',
        $indent, $width, '_' . $program, $category) . $newline;

    $category_lines{$program} = $new_line;
    push @category_names, $program;
    @category_names = sort { lc($a) cmp lc($b) || $a cmp $b } @category_names;

    if (@category_indices) {
        # The supplied constants file has contiguous blocks for each category.
        # Stop rather than move comments or unrelated entries unexpectedly.
        for (my $i = 1; $i < scalar @category_indices; $i++) {
            die "Category $category is not a contiguous group in $file\n"
                if $category_indices[$i] != $category_indices[$i - 1] + 1;
        }

        my @sorted_lines;
        foreach my $name (@category_names) {
            push @sorted_lines, $category_lines{$name};
        }
        splice @lines, $category_indices[0], scalar(@category_indices), @sorted_lines;
    }
    else {
        # A valid category may have no entries yet (e.g., picks).
        my $insert_at = $hash_end;
        while ($insert_at > $hash_start + 1 && $lines[$insert_at - 1] =~ /^\s*$/) {
            $insert_at--;
        }
        splice @lines, $insert_at, 0, $newline, $new_line;
    }

    # Write to a temporary file first, preserving the original permissions.
    my ($out, $temp_file) = tempfile('L_SU_global_constants_XXXXXX',
        DIR => dirname($file), UNLINK => 1);
    my $mode = (stat($file))[2];
    die "Cannot stat $file: $!\n" unless defined $mode;
    chmod($mode & 07777, $temp_file) or die "Cannot set permissions: $!\n";
    print {$out} @lines or die "Cannot write $temp_file: $!\n";
    close $out or die "Cannot close $temp_file: $!\n";

    my $backup_file = $file . '.bak';
    copy($file, $backup_file) or die "Cannot create $backup_file: $!\n";
    rename($temp_file, $file) or die "Cannot replace $file: $!\n";

    print "sudoc2pm_pt1.pl, added $program to category $category in alphabetical order\n";
    print "sudoc2pm_pt1.pl, backup: $backup_file\n";
    return 1;
}

1;