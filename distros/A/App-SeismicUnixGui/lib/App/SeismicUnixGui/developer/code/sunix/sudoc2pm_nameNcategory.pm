package App::SeismicUnixGui::developer::code::sunix::sudoc2pm_nameNcategory;

=head1 DOCUMENTATION


=head2 SYNOPSIS 

 PERL PROGRAM NAME: sudoc2pm_nameNcategory.pm
 AUTHOR: 	Juan Lorenzo
 DATE: 		June 7 2022 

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
$developer_sunix_categories[3]  = sudoc2pm_nameNcategory->VERSION('0.1.1');'filter';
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

  sudoc2pm_pt1.pl uses this package
  
  
  sudoc 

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

# Load modules
use aliased 'App::SeismicUnixGui::misc::manage_files_by2';
# ... and import function from a module
use File::Basename qw(dirname);
use File::Spec;

# instantiate class; create object from class
my $file     = manage_files_by2->new();

my $inbound = File::Spec->catfile(
    dirname(__FILE__),
    'nameNcategory.txt'
);

# my $inbound = './' . 'nameNcategory'.'.txt';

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
my $num_categories = scalar(@categories) -2;

		my $spacer            		    = " ";
		my $aref              		    = $file->read_2cols_aref( $inbound, $spacer );
		my @array             		    = @$aref;
		my $selected_program_name_aref  = $array[0];
		my $sunix_category_name_aref    = $array[1];
		my @selected_program_name       = @$selected_program_name_aref;
		my @sunix_category_name	        = @$sunix_category_name_aref;
		
		
print("sudoc2pm_nameNcategory,selected_program_name = @{$array[0]}\n");			
print("sudoc2pm_nameNcategory,selected_program_name = @selected_program_name\n");
print("sudoc2pm_nameNcategory,sunix_category_name   = @sunix_category_name\n");
print("sudoc2pm_nameNcategory,sunix_category_number =", get_category_index(),"\n");	

sub get_selected_program_name {

	my ($self) = @_;
	my $result;

	if ( length $selected_program_name[0] ) {
		
       $result = $selected_program_name[0];
       
	}
	else {
		print("sudoc2pm_nameNcategory  missing  program name\n");
	}
	return ($result);
}

sub get_category_index{

	my ($self) = @_;
	my $result;

	if ( length $sunix_category_name[0] ) {
		
     for (my $i=0; $i<=$num_categories; $i++) {

       if ($categories[$i] eq $sunix_category_name[0]) {
         print "Index = $i\n";
         $result = $i;
		 last;
	   }
	   else {
		 print("sudoc2pm_nameNcategory, missing sunix category name\n");
	   }
	 }
	}

	return ($result);
}

1;
