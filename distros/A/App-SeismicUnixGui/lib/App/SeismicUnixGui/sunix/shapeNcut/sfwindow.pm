package App::SeismicUnixGui::sunix::shapeNcut::sfwindow;

=encoding utf8

=head1 NAME

sfwindow - Window a portion of a dataset. 

=head1 SYNOPSIS

    sfwindow < in.rsf > out.rsf verb=n squeeze=y j#=(1,...) d#=(d1,d2,...) f#=(0,...) min#=(o1,o2,,...) n#=(0,...) max#=(o1+(n1-1)*d1,o2+(n1-1)*d2,,...)

=head1 COMMENTS

Other parameters from the command line are passed to the output (similar to sfput).

=head1 PARAMETERS

=head2 d1

B<Type:> float

sampling in dimension 1  (Madagascar default: (d1,d2,...))

=head2 d2

B<Type:> float

sampling in dimension 2  (Madagascar default: (d1,d2,...))

=head2 d3

B<Type:> float

sampling in dimension 3  (Madagascar default: (d1,d2,...))

=head2 d4

B<Type:> float

sampling in dimension 4  (Madagascar default: (d1,d2,...))

=head2 d5

B<Type:> float

sampling in dimension 5  (Madagascar default: (d1,d2,...))

=head2 d6

B<Type:> float

sampling in dimension 6  (Madagascar default: (d1,d2,...))

=head2 d7

B<Type:> float

sampling in dimension 7  (Madagascar default: (d1,d2,...))

=head2 d8

B<Type:> float

sampling in dimension 8  (Madagascar default: (d1,d2,...))

=head2 d9

B<Type:> float

sampling in dimension 9  (Madagascar default: (d1,d2,...))

=head2 f1

B<Type:> largeint

window start in dimension 1  (Madagascar default: (0,...))

=head2 f2

B<Type:> largeint

window start in dimension 2  (Madagascar default: (0,...))

=head2 f3

B<Type:> largeint

window start in dimension 3  (Madagascar default: (0,...))

=head2 f4

B<Type:> largeint

window start in dimension 4  (Madagascar default: (0,...))

=head2 f5

B<Type:> largeint

window start in dimension 5  (Madagascar default: (0,...))

=head2 f6

B<Type:> largeint

window start in dimension 6  (Madagascar default: (0,...))

=head2 f7

B<Type:> largeint

window start in dimension 7  (Madagascar default: (0,...))

=head2 f8

B<Type:> largeint

window start in dimension 8  (Madagascar default: (0,...))

=head2 f9

B<Type:> largeint

window start in dimension 9  (Madagascar default: (0,...))

=head2 j1

B<Type:> int

jump in dimension 1  (Madagascar default: (1,...))

=head2 j2

B<Type:> int

jump in dimension 2  (Madagascar default: (1,...))

=head2 j3

B<Type:> int

jump in dimension 3  (Madagascar default: (1,...))

=head2 j4

B<Type:> int

jump in dimension 4  (Madagascar default: (1,...))

=head2 j5

B<Type:> int

jump in dimension 5  (Madagascar default: (1,...))

=head2 j6

B<Type:> int

jump in dimension 6  (Madagascar default: (1,...))

=head2 j7

B<Type:> int

jump in dimension 7  (Madagascar default: (1,...))

=head2 j8

B<Type:> int

jump in dimension 8  (Madagascar default: (1,...))

=head2 j9

B<Type:> int

jump in dimension 9  (Madagascar default: (1,...))

=head2 max1

B<Type:> float

maximum in dimension 1  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max2

B<Type:> float

maximum in dimension 2  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max3

B<Type:> float

maximum in dimension 3  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max4

B<Type:> float

maximum in dimension 4  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max5

B<Type:> float

maximum in dimension 5  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max6

B<Type:> float

maximum in dimension 6  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max7

B<Type:> float

maximum in dimension 7  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max8

B<Type:> float

maximum in dimension 8  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 max9

B<Type:> float

maximum in dimension 9  (Madagascar default: (o1+(n1-1)*d1,o2+(n1-1)*d2,,...))

=head2 min1

B<Type:> float

minimum in dimension 1  (Madagascar default: (o1,o2,,...))

=head2 min2

B<Type:> float

minimum in dimension 2  (Madagascar default: (o1,o2,,...))

=head2 min3

B<Type:> float

minimum in dimension 3  (Madagascar default: (o1,o2,,...))

=head2 min4

B<Type:> float

minimum in dimension 4  (Madagascar default: (o1,o2,,...))

=head2 min5

B<Type:> float

minimum in dimension 5  (Madagascar default: (o1,o2,,...))

=head2 min6

B<Type:> float

minimum in dimension 6  (Madagascar default: (o1,o2,,...))

=head2 min7

B<Type:> float

minimum in dimension 7  (Madagascar default: (o1,o2,,...))

=head2 min8

B<Type:> float

minimum in dimension 8  (Madagascar default: (o1,o2,,...))

=head2 min9

B<Type:> float

minimum in dimension 9  (Madagascar default: (o1,o2,,...))

=head2 n1

B<Type:> largeint

window size in dimension 1  (Madagascar default: (0,...))

=head2 n2

B<Type:> largeint

window size in dimension 2  (Madagascar default: (0,...))

=head2 n3

B<Type:> largeint

window size in dimension 3  (Madagascar default: (0,...))

=head2 n4

B<Type:> largeint

window size in dimension 4  (Madagascar default: (0,...))

=head2 n5

B<Type:> largeint

window size in dimension 5  (Madagascar default: (0,...))

=head2 n6

B<Type:> largeint

window size in dimension 6  (Madagascar default: (0,...))

=head2 n7

B<Type:> largeint

window size in dimension 7  (Madagascar default: (0,...))

=head2 n8

B<Type:> largeint

window size in dimension 8  (Madagascar default: (0,...))

=head2 n9

B<Type:> largeint

window size in dimension 9  (Madagascar default: (0,...))

=head2 squeeze

B<Type:> bool    B<Default:> y    B<Values:> [y/n]

if y, squeeze dimensions equal to 1 to the end

=head2 verb

B<Type:> bool    B<Default:> n    B<Values:> [y/n]

Verbosity flag

=head1 DIRECTORY

system/main

=head1 MODULE NOTES

=head2 User's notes (Juan Lorenzo)

untested

=cut

=head2 CHANGES and their DATES

=cut

use Moose;
our $VERSION = '0.0.1';


=head2 Import packages

=cut

use aliased 'App::SeismicUnixGui::misc::L_SU_global_constants';

use App::SeismicUnixGui::misc::SeismicUnix qw($go $in $off $on $out $ps $to $suffix_ascii $suffix_bin $suffix_ps $suffix_segy $suffix_su);
use aliased 'App::SeismicUnixGui::configs::big_streams::Project_config';


=head2 instantiation of packages

=cut

my $get					= L_SU_global_constants->new();
my $Project				= Project_config->new();
my $DATA_SEISMIC_SU		= $Project->DATA_SEISMIC_SU();
my $DATA_SEISMIC_BIN	= $Project->DATA_SEISMIC_BIN();
my $DATA_SEISMIC_TXT	= $Project->DATA_SEISMIC_TXT();

my $PS_SEISMIC      	= $Project->PS_SEISMIC();

my $var				= $get->var();
my $on				= $var->{_on};
my $off				= $var->{_off};
my $true			= $var->{_true};
my $false			= $var->{_false};
my $empty_string	= $var->{_empty_string};

=head2 Encapsulated
hash of private variables

=cut

my $sfwindow			= {
	_d1					=> '',
	_d2					=> '',
	_d3					=> '',
	_d4					=> '',
	_d5					=> '',
	_d6					=> '',
	_d7					=> '',
	_d8					=> '',
	_d9					=> '',
	_f1					=> '',
	_f2					=> '',
	_f3					=> '',
	_f4					=> '',
	_f5					=> '',
	_f6					=> '',
	_f7					=> '',
	_f8					=> '',
	_f9					=> '',
	_j1					=> '',
	_j2					=> '',
	_j3					=> '',
	_j4					=> '',
	_j5					=> '',
	_j6					=> '',
	_j7					=> '',
	_j8					=> '',
	_j9					=> '',
	_max1					=> '',
	_max2					=> '',
	_max3					=> '',
	_max4					=> '',
	_max5					=> '',
	_max6					=> '',
	_max7					=> '',
	_max8					=> '',
	_max9					=> '',
	_min1					=> '',
	_min2					=> '',
	_min3					=> '',
	_min4					=> '',
	_min5					=> '',
	_min6					=> '',
	_min7					=> '',
	_min8					=> '',
	_min9					=> '',
	_n1					=> '',
	_n2					=> '',
	_n3					=> '',
	_n4					=> '',
	_n5					=> '',
	_n6					=> '',
	_n7					=> '',
	_n8					=> '',
	_n9					=> '',
	_squeeze					=> '',
	_verb					=> '',
	_Step					=> '',
	_note					=> '',

};

=head2 sub Step

collects switches and assembles bash instructions
by adding the program name

=cut

 sub  Step {

	$sfwindow->{_Step}     = 'sfwindow'.$sfwindow->{_Step};
	return ( $sfwindow->{_Step} );

 }


=head2 sub note

collects switches and assembles bash instructions
by adding the program name

=cut

 sub  note {

	$sfwindow->{_note}     = 'sfwindow'.$sfwindow->{_note};
	return ( $sfwindow->{_note} );

 }



=head2 sub clear

=cut

 sub clear {

		$sfwindow->{_d1}			= '';
		$sfwindow->{_d2}			= '';
		$sfwindow->{_d3}			= '';
		$sfwindow->{_d4}			= '';
		$sfwindow->{_d5}			= '';
		$sfwindow->{_d6}			= '';
		$sfwindow->{_d7}			= '';
		$sfwindow->{_d8}			= '';
		$sfwindow->{_d9}			= '';
		$sfwindow->{_f1}			= '';
		$sfwindow->{_f2}			= '';
		$sfwindow->{_f3}			= '';
		$sfwindow->{_f4}			= '';
		$sfwindow->{_f5}			= '';
		$sfwindow->{_f6}			= '';
		$sfwindow->{_f7}			= '';
		$sfwindow->{_f8}			= '';
		$sfwindow->{_f9}			= '';
		$sfwindow->{_j1}			= '';
		$sfwindow->{_j2}			= '';
		$sfwindow->{_j3}			= '';
		$sfwindow->{_j4}			= '';
		$sfwindow->{_j5}			= '';
		$sfwindow->{_j6}			= '';
		$sfwindow->{_j7}			= '';
		$sfwindow->{_j8}			= '';
		$sfwindow->{_j9}			= '';
		$sfwindow->{_max1}			= '';
		$sfwindow->{_max2}			= '';
		$sfwindow->{_max3}			= '';
		$sfwindow->{_max4}			= '';
		$sfwindow->{_max5}			= '';
		$sfwindow->{_max6}			= '';
		$sfwindow->{_max7}			= '';
		$sfwindow->{_max8}			= '';
		$sfwindow->{_max9}			= '';
		$sfwindow->{_min1}			= '';
		$sfwindow->{_min2}			= '';
		$sfwindow->{_min3}			= '';
		$sfwindow->{_min4}			= '';
		$sfwindow->{_min5}			= '';
		$sfwindow->{_min6}			= '';
		$sfwindow->{_min7}			= '';
		$sfwindow->{_min8}			= '';
		$sfwindow->{_min9}			= '';
		$sfwindow->{_n1}			= '';
		$sfwindow->{_n2}			= '';
		$sfwindow->{_n3}			= '';
		$sfwindow->{_n4}			= '';
		$sfwindow->{_n5}			= '';
		$sfwindow->{_n6}			= '';
		$sfwindow->{_n7}			= '';
		$sfwindow->{_n8}			= '';
		$sfwindow->{_n9}			= '';
		$sfwindow->{_squeeze}			= '';
		$sfwindow->{_verb}			= '';
		$sfwindow->{_Step}			= '';
		$sfwindow->{_note}			= '';
 }


=head2 sub d1 


=cut

 sub d1 {

	my ( $self,$d1 )		= @_;
	if ( $d1 ne $empty_string ) {

		$sfwindow->{_d1}		= $d1;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d1='.$sfwindow->{_d1};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d1='.$sfwindow->{_d1};

	} else { 
		print("sfwindow, d1, missing d1,\n");
	 }
 }


=head2 sub d2 


=cut

 sub d2 {

	my ( $self,$d2 )		= @_;
	if ( $d2 ne $empty_string ) {

		$sfwindow->{_d2}		= $d2;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d2='.$sfwindow->{_d2};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d2='.$sfwindow->{_d2};

	} else { 
		print("sfwindow, d2, missing d2,\n");
	 }
 }


=head2 sub d3 


=cut

 sub d3 {

	my ( $self,$d3 )		= @_;
	if ( $d3 ne $empty_string ) {

		$sfwindow->{_d3}		= $d3;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d3='.$sfwindow->{_d3};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d3='.$sfwindow->{_d3};

	} else { 
		print("sfwindow, d3, missing d3,\n");
	 }
 }


=head2 sub d4 


=cut

 sub d4 {

	my ( $self,$d4 )		= @_;
	if ( $d4 ne $empty_string ) {

		$sfwindow->{_d4}		= $d4;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d4='.$sfwindow->{_d4};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d4='.$sfwindow->{_d4};

	} else { 
		print("sfwindow, d4, missing d4,\n");
	 }
 }


=head2 sub d5 


=cut

 sub d5 {

	my ( $self,$d5 )		= @_;
	if ( $d5 ne $empty_string ) {

		$sfwindow->{_d5}		= $d5;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d5='.$sfwindow->{_d5};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d5='.$sfwindow->{_d5};

	} else { 
		print("sfwindow, d5, missing d5,\n");
	 }
 }


=head2 sub d6 


=cut

 sub d6 {

	my ( $self,$d6 )		= @_;
	if ( $d6 ne $empty_string ) {

		$sfwindow->{_d6}		= $d6;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d6='.$sfwindow->{_d6};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d6='.$sfwindow->{_d6};

	} else { 
		print("sfwindow, d6, missing d6,\n");
	 }
 }


=head2 sub d7 


=cut

 sub d7 {

	my ( $self,$d7 )		= @_;
	if ( $d7 ne $empty_string ) {

		$sfwindow->{_d7}		= $d7;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d7='.$sfwindow->{_d7};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d7='.$sfwindow->{_d7};

	} else { 
		print("sfwindow, d7, missing d7,\n");
	 }
 }


=head2 sub d8 


=cut

 sub d8 {

	my ( $self,$d8 )		= @_;
	if ( $d8 ne $empty_string ) {

		$sfwindow->{_d8}		= $d8;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d8='.$sfwindow->{_d8};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d8='.$sfwindow->{_d8};

	} else { 
		print("sfwindow, d8, missing d8,\n");
	 }
 }


=head2 sub d9 


=cut

 sub d9 {

	my ( $self,$d9 )		= @_;
	if ( $d9 ne $empty_string ) {

		$sfwindow->{_d9}		= $d9;
		$sfwindow->{_note}		= $sfwindow->{_note}.' d9='.$sfwindow->{_d9};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' d9='.$sfwindow->{_d9};

	} else { 
		print("sfwindow, d9, missing d9,\n");
	 }
 }


=head2 sub f1 


=cut

 sub f1 {

	my ( $self,$f1 )		= @_;
	if ( $f1 ne $empty_string ) {

		$sfwindow->{_f1}		= $f1;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f1='.$sfwindow->{_f1};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f1='.$sfwindow->{_f1};

	} else { 
		print("sfwindow, f1, missing f1,\n");
	 }
 }


=head2 sub f2 


=cut

 sub f2 {

	my ( $self,$f2 )		= @_;
	if ( $f2 ne $empty_string ) {

		$sfwindow->{_f2}		= $f2;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f2='.$sfwindow->{_f2};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f2='.$sfwindow->{_f2};

	} else { 
		print("sfwindow, f2, missing f2,\n");
	 }
 }


=head2 sub f3 


=cut

 sub f3 {

	my ( $self,$f3 )		= @_;
	if ( $f3 ne $empty_string ) {

		$sfwindow->{_f3}		= $f3;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f3='.$sfwindow->{_f3};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f3='.$sfwindow->{_f3};

	} else { 
		print("sfwindow, f3, missing f3,\n");
	 }
 }


=head2 sub f4 


=cut

 sub f4 {

	my ( $self,$f4 )		= @_;
	if ( $f4 ne $empty_string ) {

		$sfwindow->{_f4}		= $f4;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f4='.$sfwindow->{_f4};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f4='.$sfwindow->{_f4};

	} else { 
		print("sfwindow, f4, missing f4,\n");
	 }
 }


=head2 sub f5 


=cut

 sub f5 {

	my ( $self,$f5 )		= @_;
	if ( $f5 ne $empty_string ) {

		$sfwindow->{_f5}		= $f5;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f5='.$sfwindow->{_f5};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f5='.$sfwindow->{_f5};

	} else { 
		print("sfwindow, f5, missing f5,\n");
	 }
 }


=head2 sub f6 


=cut

 sub f6 {

	my ( $self,$f6 )		= @_;
	if ( $f6 ne $empty_string ) {

		$sfwindow->{_f6}		= $f6;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f6='.$sfwindow->{_f6};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f6='.$sfwindow->{_f6};

	} else { 
		print("sfwindow, f6, missing f6,\n");
	 }
 }


=head2 sub f7 


=cut

 sub f7 {

	my ( $self,$f7 )		= @_;
	if ( $f7 ne $empty_string ) {

		$sfwindow->{_f7}		= $f7;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f7='.$sfwindow->{_f7};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f7='.$sfwindow->{_f7};

	} else { 
		print("sfwindow, f7, missing f7,\n");
	 }
 }


=head2 sub f8 


=cut

 sub f8 {

	my ( $self,$f8 )		= @_;
	if ( $f8 ne $empty_string ) {

		$sfwindow->{_f8}		= $f8;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f8='.$sfwindow->{_f8};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f8='.$sfwindow->{_f8};

	} else { 
		print("sfwindow, f8, missing f8,\n");
	 }
 }


=head2 sub f9 


=cut

 sub f9 {

	my ( $self,$f9 )		= @_;
	if ( $f9 ne $empty_string ) {

		$sfwindow->{_f9}		= $f9;
		$sfwindow->{_note}		= $sfwindow->{_note}.' f9='.$sfwindow->{_f9};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' f9='.$sfwindow->{_f9};

	} else { 
		print("sfwindow, f9, missing f9,\n");
	 }
 }


=head2 sub j1 


=cut

 sub j1 {

	my ( $self,$j1 )		= @_;
	if ( $j1 ne $empty_string ) {

		$sfwindow->{_j1}		= $j1;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j1='.$sfwindow->{_j1};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j1='.$sfwindow->{_j1};

	} else { 
		print("sfwindow, j1, missing j1,\n");
	 }
 }


=head2 sub j2 


=cut

 sub j2 {

	my ( $self,$j2 )		= @_;
	if ( $j2 ne $empty_string ) {

		$sfwindow->{_j2}		= $j2;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j2='.$sfwindow->{_j2};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j2='.$sfwindow->{_j2};

	} else { 
		print("sfwindow, j2, missing j2,\n");
	 }
 }


=head2 sub j3 


=cut

 sub j3 {

	my ( $self,$j3 )		= @_;
	if ( $j3 ne $empty_string ) {

		$sfwindow->{_j3}		= $j3;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j3='.$sfwindow->{_j3};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j3='.$sfwindow->{_j3};

	} else { 
		print("sfwindow, j3, missing j3,\n");
	 }
 }


=head2 sub j4 


=cut

 sub j4 {

	my ( $self,$j4 )		= @_;
	if ( $j4 ne $empty_string ) {

		$sfwindow->{_j4}		= $j4;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j4='.$sfwindow->{_j4};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j4='.$sfwindow->{_j4};

	} else { 
		print("sfwindow, j4, missing j4,\n");
	 }
 }


=head2 sub j5 


=cut

 sub j5 {

	my ( $self,$j5 )		= @_;
	if ( $j5 ne $empty_string ) {

		$sfwindow->{_j5}		= $j5;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j5='.$sfwindow->{_j5};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j5='.$sfwindow->{_j5};

	} else { 
		print("sfwindow, j5, missing j5,\n");
	 }
 }


=head2 sub j6 


=cut

 sub j6 {

	my ( $self,$j6 )		= @_;
	if ( $j6 ne $empty_string ) {

		$sfwindow->{_j6}		= $j6;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j6='.$sfwindow->{_j6};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j6='.$sfwindow->{_j6};

	} else { 
		print("sfwindow, j6, missing j6,\n");
	 }
 }


=head2 sub j7 


=cut

 sub j7 {

	my ( $self,$j7 )		= @_;
	if ( $j7 ne $empty_string ) {

		$sfwindow->{_j7}		= $j7;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j7='.$sfwindow->{_j7};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j7='.$sfwindow->{_j7};

	} else { 
		print("sfwindow, j7, missing j7,\n");
	 }
 }


=head2 sub j8 


=cut

 sub j8 {

	my ( $self,$j8 )		= @_;
	if ( $j8 ne $empty_string ) {

		$sfwindow->{_j8}		= $j8;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j8='.$sfwindow->{_j8};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j8='.$sfwindow->{_j8};

	} else { 
		print("sfwindow, j8, missing j8,\n");
	 }
 }


=head2 sub j9 


=cut

 sub j9 {

	my ( $self,$j9 )		= @_;
	if ( $j9 ne $empty_string ) {

		$sfwindow->{_j9}		= $j9;
		$sfwindow->{_note}		= $sfwindow->{_note}.' j9='.$sfwindow->{_j9};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' j9='.$sfwindow->{_j9};

	} else { 
		print("sfwindow, j9, missing j9,\n");
	 }
 }


=head2 sub max1 


=cut

 sub max1 {

	my ( $self,$max1 )		= @_;
	if ( $max1 ne $empty_string ) {

		$sfwindow->{_max1}		= $max1;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max1='.$sfwindow->{_max1};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max1='.$sfwindow->{_max1};

	} else { 
		print("sfwindow, max1, missing max1,\n");
	 }
 }


=head2 sub max2 


=cut

 sub max2 {

	my ( $self,$max2 )		= @_;
	if ( $max2 ne $empty_string ) {

		$sfwindow->{_max2}		= $max2;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max2='.$sfwindow->{_max2};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max2='.$sfwindow->{_max2};

	} else { 
		print("sfwindow, max2, missing max2,\n");
	 }
 }


=head2 sub max3 


=cut

 sub max3 {

	my ( $self,$max3 )		= @_;
	if ( $max3 ne $empty_string ) {

		$sfwindow->{_max3}		= $max3;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max3='.$sfwindow->{_max3};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max3='.$sfwindow->{_max3};

	} else { 
		print("sfwindow, max3, missing max3,\n");
	 }
 }


=head2 sub max4 


=cut

 sub max4 {

	my ( $self,$max4 )		= @_;
	if ( $max4 ne $empty_string ) {

		$sfwindow->{_max4}		= $max4;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max4='.$sfwindow->{_max4};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max4='.$sfwindow->{_max4};

	} else { 
		print("sfwindow, max4, missing max4,\n");
	 }
 }


=head2 sub max5 


=cut

 sub max5 {

	my ( $self,$max5 )		= @_;
	if ( $max5 ne $empty_string ) {

		$sfwindow->{_max5}		= $max5;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max5='.$sfwindow->{_max5};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max5='.$sfwindow->{_max5};

	} else { 
		print("sfwindow, max5, missing max5,\n");
	 }
 }


=head2 sub max6 


=cut

 sub max6 {

	my ( $self,$max6 )		= @_;
	if ( $max6 ne $empty_string ) {

		$sfwindow->{_max6}		= $max6;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max6='.$sfwindow->{_max6};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max6='.$sfwindow->{_max6};

	} else { 
		print("sfwindow, max6, missing max6,\n");
	 }
 }


=head2 sub max7 


=cut

 sub max7 {

	my ( $self,$max7 )		= @_;
	if ( $max7 ne $empty_string ) {

		$sfwindow->{_max7}		= $max7;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max7='.$sfwindow->{_max7};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max7='.$sfwindow->{_max7};

	} else { 
		print("sfwindow, max7, missing max7,\n");
	 }
 }


=head2 sub max8 


=cut

 sub max8 {

	my ( $self,$max8 )		= @_;
	if ( $max8 ne $empty_string ) {

		$sfwindow->{_max8}		= $max8;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max8='.$sfwindow->{_max8};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max8='.$sfwindow->{_max8};

	} else { 
		print("sfwindow, max8, missing max8,\n");
	 }
 }


=head2 sub max9 


=cut

 sub max9 {

	my ( $self,$max9 )		= @_;
	if ( $max9 ne $empty_string ) {

		$sfwindow->{_max9}		= $max9;
		$sfwindow->{_note}		= $sfwindow->{_note}.' max9='.$sfwindow->{_max9};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' max9='.$sfwindow->{_max9};

	} else { 
		print("sfwindow, max9, missing max9,\n");
	 }
 }


=head2 sub min1 


=cut

 sub min1 {

	my ( $self,$min1 )		= @_;
	if ( $min1 ne $empty_string ) {

		$sfwindow->{_min1}		= $min1;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min1='.$sfwindow->{_min1};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min1='.$sfwindow->{_min1};

	} else { 
		print("sfwindow, min1, missing min1,\n");
	 }
 }


=head2 sub min2 


=cut

 sub min2 {

	my ( $self,$min2 )		= @_;
	if ( $min2 ne $empty_string ) {

		$sfwindow->{_min2}		= $min2;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min2='.$sfwindow->{_min2};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min2='.$sfwindow->{_min2};

	} else { 
		print("sfwindow, min2, missing min2,\n");
	 }
 }


=head2 sub min3 


=cut

 sub min3 {

	my ( $self,$min3 )		= @_;
	if ( $min3 ne $empty_string ) {

		$sfwindow->{_min3}		= $min3;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min3='.$sfwindow->{_min3};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min3='.$sfwindow->{_min3};

	} else { 
		print("sfwindow, min3, missing min3,\n");
	 }
 }


=head2 sub min4 


=cut

 sub min4 {

	my ( $self,$min4 )		= @_;
	if ( $min4 ne $empty_string ) {

		$sfwindow->{_min4}		= $min4;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min4='.$sfwindow->{_min4};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min4='.$sfwindow->{_min4};

	} else { 
		print("sfwindow, min4, missing min4,\n");
	 }
 }


=head2 sub min5 


=cut

 sub min5 {

	my ( $self,$min5 )		= @_;
	if ( $min5 ne $empty_string ) {

		$sfwindow->{_min5}		= $min5;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min5='.$sfwindow->{_min5};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min5='.$sfwindow->{_min5};

	} else { 
		print("sfwindow, min5, missing min5,\n");
	 }
 }


=head2 sub min6 


=cut

 sub min6 {

	my ( $self,$min6 )		= @_;
	if ( $min6 ne $empty_string ) {

		$sfwindow->{_min6}		= $min6;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min6='.$sfwindow->{_min6};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min6='.$sfwindow->{_min6};

	} else { 
		print("sfwindow, min6, missing min6,\n");
	 }
 }


=head2 sub min7 


=cut

 sub min7 {

	my ( $self,$min7 )		= @_;
	if ( $min7 ne $empty_string ) {

		$sfwindow->{_min7}		= $min7;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min7='.$sfwindow->{_min7};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min7='.$sfwindow->{_min7};

	} else { 
		print("sfwindow, min7, missing min7,\n");
	 }
 }


=head2 sub min8 


=cut

 sub min8 {

	my ( $self,$min8 )		= @_;
	if ( $min8 ne $empty_string ) {

		$sfwindow->{_min8}		= $min8;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min8='.$sfwindow->{_min8};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min8='.$sfwindow->{_min8};

	} else { 
		print("sfwindow, min8, missing min8,\n");
	 }
 }


=head2 sub min9 


=cut

 sub min9 {

	my ( $self,$min9 )		= @_;
	if ( $min9 ne $empty_string ) {

		$sfwindow->{_min9}		= $min9;
		$sfwindow->{_note}		= $sfwindow->{_note}.' min9='.$sfwindow->{_min9};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' min9='.$sfwindow->{_min9};

	} else { 
		print("sfwindow, min9, missing min9,\n");
	 }
 }


=head2 sub n1 


=cut

 sub n1 {

	my ( $self,$n1 )		= @_;
	if ( $n1 ne $empty_string ) {

		$sfwindow->{_n1}		= $n1;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n1='.$sfwindow->{_n1};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n1='.$sfwindow->{_n1};

	} else { 
		print("sfwindow, n1, missing n1,\n");
	 }
 }


=head2 sub n2 


=cut

 sub n2 {

	my ( $self,$n2 )		= @_;
	if ( $n2 ne $empty_string ) {

		$sfwindow->{_n2}		= $n2;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n2='.$sfwindow->{_n2};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n2='.$sfwindow->{_n2};

	} else { 
		print("sfwindow, n2, missing n2,\n");
	 }
 }


=head2 sub n3 


=cut

 sub n3 {

	my ( $self,$n3 )		= @_;
	if ( $n3 ne $empty_string ) {

		$sfwindow->{_n3}		= $n3;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n3='.$sfwindow->{_n3};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n3='.$sfwindow->{_n3};

	} else { 
		print("sfwindow, n3, missing n3,\n");
	 }
 }


=head2 sub n4 


=cut

 sub n4 {

	my ( $self,$n4 )		= @_;
	if ( $n4 ne $empty_string ) {

		$sfwindow->{_n4}		= $n4;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n4='.$sfwindow->{_n4};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n4='.$sfwindow->{_n4};

	} else { 
		print("sfwindow, n4, missing n4,\n");
	 }
 }


=head2 sub n5 


=cut

 sub n5 {

	my ( $self,$n5 )		= @_;
	if ( $n5 ne $empty_string ) {

		$sfwindow->{_n5}		= $n5;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n5='.$sfwindow->{_n5};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n5='.$sfwindow->{_n5};

	} else { 
		print("sfwindow, n5, missing n5,\n");
	 }
 }


=head2 sub n6 


=cut

 sub n6 {

	my ( $self,$n6 )		= @_;
	if ( $n6 ne $empty_string ) {

		$sfwindow->{_n6}		= $n6;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n6='.$sfwindow->{_n6};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n6='.$sfwindow->{_n6};

	} else { 
		print("sfwindow, n6, missing n6,\n");
	 }
 }


=head2 sub n7 


=cut

 sub n7 {

	my ( $self,$n7 )		= @_;
	if ( $n7 ne $empty_string ) {

		$sfwindow->{_n7}		= $n7;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n7='.$sfwindow->{_n7};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n7='.$sfwindow->{_n7};

	} else { 
		print("sfwindow, n7, missing n7,\n");
	 }
 }


=head2 sub n8 


=cut

 sub n8 {

	my ( $self,$n8 )		= @_;
	if ( $n8 ne $empty_string ) {

		$sfwindow->{_n8}		= $n8;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n8='.$sfwindow->{_n8};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n8='.$sfwindow->{_n8};

	} else { 
		print("sfwindow, n8, missing n8,\n");
	 }
 }


=head2 sub n9 


=cut

 sub n9 {

	my ( $self,$n9 )		= @_;
	if ( $n9 ne $empty_string ) {

		$sfwindow->{_n9}		= $n9;
		$sfwindow->{_note}		= $sfwindow->{_note}.' n9='.$sfwindow->{_n9};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' n9='.$sfwindow->{_n9};

	} else { 
		print("sfwindow, n9, missing n9,\n");
	 }
 }


=head2 sub squeeze 


=cut

 sub squeeze {

	my ( $self,$squeeze )		= @_;
	if ( $squeeze ne $empty_string ) {

		$sfwindow->{_squeeze}		= $squeeze;
		$sfwindow->{_note}		= $sfwindow->{_note}.' squeeze='.$sfwindow->{_squeeze};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' squeeze='.$sfwindow->{_squeeze};

	} else { 
		print("sfwindow, squeeze, missing squeeze,\n");
	 }
 }


=head2 sub verb 


=cut

 sub verb {

	my ( $self,$verb )		= @_;
	if ( $verb ne $empty_string ) {

		$sfwindow->{_verb}		= $verb;
		$sfwindow->{_note}		= $sfwindow->{_note}.' verb='.$sfwindow->{_verb};
		$sfwindow->{_Step}		= $sfwindow->{_Step}.' verb='.$sfwindow->{_verb};

	} else { 
		print("sfwindow, verb, missing verb,\n");
	 }
 }


=head2 sub get_max_index

max index = number of input variables -1
 
=cut
 
sub get_max_index {
 	  my ($self) = @_;
    my $max_index = 55;

    return($max_index);
}
 
 
1;