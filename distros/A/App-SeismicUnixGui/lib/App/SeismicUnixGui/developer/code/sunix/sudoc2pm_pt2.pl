
=head1 DOCUMENTATION

=head2 SYNOPSIS

PROGRAM NAME:  sudoc2pm_pt2.pl							

 AUTHOR: Juan Lorenzo
 DATE:   Septmber 11, 2021 
 DESCRIPTION: update 
 			  spec-file to include correct
 			  bindings of the screen parameters 
 			  
 Version: 0.0.2
 Registers missing colon and slash paths in misc/L_SU_path.pm before updating bindings.

=head2 USE

=head4 Examples

=head3 NOTES

A "program_name"_changes.txt file may be needed,
but is not necessary always.
If this file is not found, then no changes.

This file will prepare the *_spec.pm file
with the correct bindings for the screen
parameters.	

Selected changes are taken from files:
"program_name"_changes.txt
i.e., A *changes file in required

A "program_name"_changes.txt file is found
within the Stripped/"program_group_name"/ directory
e.g., for suk2mig3d: as ~migration/suk2mig3d_changes.txt:

3 su
2 bin
4 su
7 bin

You are now ready to run the current scripy.
You may have to run this current script manually
from within its directory e.g., ~developer/code/sunix/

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
$developer_sunix_categories[16] = '';
  	

=head2 CHANGES and their DATES

B<Version 0.0.2, December 17, 2026>

Before updating the GUI bindings, the script reads the program and
category from C<nameNcategory.txt> and uses C<get_category_index()>
to obtain the category number. For example, C<sukdmig3d migration>
selects category 6.

The script adds missing entries to both specification path tables in
C<misc/L_SU_path.pm>. The Perl package path uses C<::> and the file
system path uses C</>. Registration runs even when the program has
no optional changes file.

Matching entries remain unchanged. A duplicate or conflicting entry
stops the update before the script writes either table. When a change
is needed, the script saves a backup beside C<L_SU_path.pm> and
prints its location after the update.

Automatically modify *_spec to include bindings to directories by
in including a file within the correct category directory
e.g., :
~/Stripped/migration/sumigps_changes.txt

Bindings are used to link a right-click to a directory
where the output files are stored.


=cut

use Moose;
use FindBin qw($RealBin);
use File::Spec;
use File::Temp qw(tempfile);
use File::Copy qw(copy);
use File::Basename qw(dirname);
our $VERSION = '0.0.2';
use aliased 'App::SeismicUnixGui::developer::code::sunix::sudoc2pm_nameNcategory';
use aliased 'App::SeismicUnixGui::developer::code::sunix::update';

my $sudoc2pm_nameNcategory    = sudoc2pm_nameNcategory->new();
my $update = update->new();

my $selected_program_name = $sudoc2pm_nameNcategory->get_selected_program_name();
my $sunix_category_number = $sudoc2pm_nameNcategory->get_category_index();

# Register both GUI paths even when there is no changes file.
register_spec_paths(File::Spec->catfile($RealBin, "..", "..", "..", "misc", "L_SU_path.pm"),
    $selected_program_name, $sunix_category_number);

my $spec_changes_base_file_name = $selected_program_name.'_changes';

$update->set_program( $selected_program_name, $sunix_category_number );
$update->set_spec_changes_base_file_name($spec_changes_base_file_name);
$update->set_spec_changes();
$update->spec_changes();
$update->set_changes();

sub register_spec_paths {
    my ($file, $program, $category) = @_;
    die "Invalid program or category\n" unless defined $program && defined $category
        && $program =~ /\A[A-Za-z_]\w*\z/ && $category =~ /\A[0-9]+\z/;

    open my $in, '<', $file or die "Cannot read $file: $!";
    my @lines = <$in>;
    close $in or die "Cannot close $file: $!";
    die "Unknown category $category in $file\n"
        unless grep { /^\s*\$developer_sunix_categories\[$category\]\s*=\s*'[^']+'/ } @lines;

    my $changed = 0;
    for my $kind (qw(colon slash)) {
        my $sep = $kind eq 'colon' ? '::' : '/';
        my $rhs = '$global_libs_w_' . $kind . "->{_specs} . '$sep'";
        my $suffix = '. $developer_sunix_categories[' . $category . '],';
        my @starts = grep { $lines[$_] =~ /^\s*my \$specifications_path_w_$kind\s*=\s*\{\s*$/ } 0..$#lines;
        die "Expected one $kind path table\n" unless @starts == 1;
        my $start = $starts[0] + 1;
        my ($end) = grep { $lines[$_] =~ /^\s*\};\s*$/ } $start..$#lines;
        die "Unterminated $kind table\n" unless defined $end;
        my @keys = grep { $lines[$_] =~ /^\s*['"]?_\Q$program\E['"]?\s*=>/ } $start..$end-1;
        if (@keys) {
            my $i = $keys[0];
            die "Duplicate or conflicting $kind path for $program in $file\n"
                unless @keys == 1 && $lines[$i] =~ /=>\s*\Q$rhs\E\s*$/
                    && $lines[$i+1] =~ /^\s*\Q$suffix\E\s*$/;
            next;
        }

        # Insert after the last program in this category.
        my $at = $end;
        for my $i ($start..$end-1) {
            $at = $i + 1 if $lines[$i] =~ /^\s*\Q$suffix\E\s*$/;
        }
        splice @lines, $at, 0, "\t_$program => $rhs\n", "\t  $suffix\n";
        $changed++;
    }
    return unless $changed;

    my ($out, $tmp) = tempfile('L_SU_path_XXXXXX', DIR => dirname($file), UNLINK => 1);
    print {$out} @lines or die "Cannot write $tmp: $!";
    close $out or die "Cannot close $tmp: $!";
    my $mode = (stat $file)[2] // die "Cannot stat $file: $!";
    chmod($mode & 0777, $tmp) or die "Cannot chmod $tmp: $!";
    my $backup = "$tmp.bak";
    copy($file, $backup) or die "Cannot back up $file: $!";
    rename($tmp, $file) or die "Cannot replace $file: $!";
    print "Added $changed path(s) for $program in $file. Backup saved at $backup\n";
}
