package App::SeismicUnixGui::developer::code::sunix::sfdoc2pm_nameNcategory;

=head1 DOCUMENTATION


=head2 SYNOPSIS 

 PERL PROGRAM NAME: sfdoc2pm_nameNcategory.pm
 AUTHOR: 	Juan Lorenzo
 DATE: 		December 17 2026 

 DESCRIPTION 
 Name of the program
 and its program-group number
 which will be used to incorporate this sunix module 
 into the L_SU GUIB

 BASED ON:
 Version 0.1 
 
 
=cut

=head2 USE
 state program name and its program name group

=head3 NOTES

Array of program group names,
and their directory namesakes:
 		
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

=head4 Examples

  sfdoc2pm_pt1.pl uses this package
  
  
  sfdoc 

=head3 SEISMIC UNIX NOTES


=head2 CHANGES and their DATES
Inherited all from sudoc2pm_nameNcategory.pm now deprecated
Dec. 8, 2026 
changed from reading a number for a category to
reading a category name that is internally converted to 
an index

#my $sunix_category_number = 8;
#my $sunix_category_name   = 'NMO_Vel_Stk';
#my $selected_program_name = 'sustkvel';

=cut 

=head2 Notes from bash
 
=cut 

use Moose;
our $VERSION = '0.1.0';

use File::Basename qw(dirname);
use File::Spec;

my @categories = (
 'data',
 'datum',
 'plot',
 'filter',
 'header',
 'inversion',
 'migration',
 'model',
 'NMO_Vel_Stk',
 'par',
 'picks',
 'shapeNcut',
 'shell',
 'statsMath',
 'transform',
 'well',
 'unix',
 '',
);

sub selection {
    my $path = File::Spec->catfile(dirname(__FILE__), 'sfnameNcategory.txt');
    open my $fh, '<', $path or die "Cannot read $path: $!";
    while (my $line = <$fh>) {
        next if $line =~ /^\s*(?:#|$)/;
        my ($name, $category) = split ' ', $line;
        die "Expected program and category in $path (example: sfget data)\n"
            unless defined $category && $name =~ /^sf\w+$/;
        for my $i (0 .. $#categories) {
            return ($name, $i, $category) if $categories[$i] eq $category;
        }
        die "Unknown category '$category' in $path\n";
    }
    die "No program selected in $path\n";
}
sub get_selected_program_name { return ($_[0]->selection)[0] }
sub get_category_index { return ($_[0]->selection)[1] }
1;
