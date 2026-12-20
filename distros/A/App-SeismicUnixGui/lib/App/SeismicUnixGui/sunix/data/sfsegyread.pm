package App::SeismicUnixGui::sunix::data::sfsegyread;

=encoding utf8

=head1 NAME

sfsegyread - Convert a SEG-Y or SU dataset to RSF.

=head1 SYNOPSIS

    sfsegyread mask=msk.rsf > out.rsf tfile=hdr.rsf verb=n su= suxdr=n endian=y n2=0 format= ns=0 nsbyte=0 tape= hfile= bfile= read=

=head1 COMMENTS

Data headers and trace headers are separated from the data.

"suread" is equivalent to "segyread su=y"

SEGY key names:

tracl: trace sequence number within line 0

tracr: trace sequence number within reel 4

fldr:     field record number 8 

tracf:    trace number within field record 12 

ep:       energy source point number 16 

cdp:      CDP ensemble number 20 

cdpt:     trace number within CDP ensemble 24 

trid:     trace identification code:

1 = seismic data

2 = dead

3 = dummy

4 = time break

5 = uphole

6 = sweep

7 = timing

8 = water break

9---, N = optional use (N = 32,767) 28 

nvs:      number of vertically summed traces 30 

nhs:      number of horizontally summed traces 32 

duse:     data use:

1 = production

2 = test 34

offset:   distance from source point to receiver

group (negative if opposite to direction

in which the line was shot) 36 

gelev:    receiver group elevation from sea level

(above sea level is positive) 40 

selev:    source elevation from sea level

(above sea level is positive) 44 

sdepth:   source depth (positive) 48 

gdel:     datum elevation at receiver group 52 

sdel:     datum elevation at source 56 

swdep:    water depth at source 60 

gwdep:    water depth at receiver group 64 

scalel:   scale factor for previous 7 entries

with value plus or minus 10 to the

power 0, 1, 2, 3, or 4 (if positive,

multiply, if negative divide) 68 

scalco:   scale factor for next 4 entries

with value plus or minus 10 to the

power 0, 1, 2, 3, or 4 (if positive,

multiply, if negative divide) 70 

sx:       X source coordinate 72 

sy:       Y source coordinate 76 

gx:       X group coordinate 80 

gy:       Y group coordinate 84 

counit:   coordinate units code:

for previous four entries

1 = length (meters or feet)

2 = seconds of arc (in this case, the

X values are unsigned longitude and the Y values

are latitude, a positive value designates

the number of seconds east of Greenwich

or north of the equator 88 

wevel:     weathering velocity 90 

swevel:    subweathering velocity 92 

sut:       uphole time at source 94 

gut:       uphole time at receiver group 96 

sstat:     source static correction 98 

gstat:     group static correction 100 

tstat:     total static applied 102 

laga:      lag time A, time in ms between end of 240-

byte trace identification header and time

break, positive if time break occurs after

end of header, time break is defined as

the initiation pulse which maybe recorded

on an auxiliary trace or as otherwise

specified by the recording system 104 

lagb:      lag time B, time in ms between the time

break and the initiation time of the energy source,

may be positive or negative 106 

delrt:     delay recording time, time in ms between

initiation time of energy source and time

when recording of data samples begins

(for deep water work if recording does not

start at zero time) 108 

muts:      mute time--start 110 

mute:      mute time--end 112 

ns:        number of samples in this trace 114 

dt:        sample interval, in micro-seconds 116 

gain:      gain type of field instruments code:

1 = fixed

2 = binary

3 = floating point

4 ---- N = optional use 118 

igc:       instrument gain constant 120 

igi:       instrument early or initial gain 122 

corr:      correlated:

1 = no

2 = yes 124

sfs:       sweep frequency at start 126 

sfe:       sweep frequency at end 128 

slen:      sweep length in ms 130 

styp:      sweep type code:

1 = linear

2 = cos-squared

3 = other 132

stas:      sweep trace length at start in ms 134 

stae:      sweep trace length at end in ms 136 

tatyp:     taper type: 1=linear, 2=cos^2, 3=other 138 

afilf:     alias filter frequency if used 140 

afils:     alias filter slope 142 

nofilf:    notch filter frequency if used 144 

nofils:    notch filter slope 146 

lcf:       low cut frequency if used 148 

hcf:       high cut frequncy if used 150 

lcs:       low cut slope 152 

hcs:       high cut slope 154 

year:      year data recorded 156 

day:       day of year 158 

hour:      hour of day (24 hour clock) 160 

minute:    minute of hour 162 

sec:       second of minute 164 

timbas:    time basis code:

1 = local

2 = GMT

3 = other 166

trwf:      trace weighting factor, defined as 1/2^N

volts for the least sigificant bit 168 

grnors:    geophone group number of roll switch

position one 170

grnofr:    geophone group number of trace one within

original field record 172

grnlof:    geophone group number of last trace within

original field record 174

gaps:      gap size (total number of groups dropped) 176 

otrav:     overtravel taper code: 

1 = down (or behind)

2 = up (or ahead) 178

cdpx:   X coordinate of CDP 180

cdpy:   Y coordinate of CDP 184

iline:  in-line number 188 

xline:  cross-line number 192

shnum:  shotpoint number 196

shsca:  shotpoint scalar 200

tval:   trace value meas. 202

tconst4: transduction const 204

tconst2: transduction const 208

tunits:  transduction units 210

device:  device identifier 212

tscalar: time scalar 214

stype:   source type 216

sendir:  source energy dir. 218

unknown: unknown 222

smeas4:  source measurement 224

smeas2:  source measurement 228

smeasu:  source measurement unit 230 

unass1:  unassigned 232

unass2:  unassigned 236

additional keys can be created in the output trace headers

The parameters key1, key2, ... key# are used to additional keys.   

The keys must be unique and different from the SEGY key names above.

The input header byte location and lengths must also be defined.  

This capability is described in an example that defines a new keys 

iline1 from byte 220 and xline1 from byte 224:

	  key1=iline1 iline1=220 key1_len=4 \ 

key2=xline1 xline1=224 key2_len=4 \

key#_len defaults to 4

=head1 PARAMETERS

=head2 bfile

B<Type:> string

output binary data header file

=head2 endian

B<Type:> bool    B<Default:> y    B<Values:> [y/n]

Whether to automatically estimate endianness or not

=head2 format

B<Type:> int    B<Values:> [1,2,3,5]

Data format.

           The default is taken from binary header for segy input.

	   Default is 5 for su input.

	   1 is IBM floating point

	   2 is 4-byte integer

	   3 is 2-byte integer

	   5 is IEEE floating point

       6 is native_float (same as RSF binary default)

	   7 is 1-byte integer

=head2 hfile

B<Type:> string

output text data header file

=head2 mask

B<Type:> string

optional header mask for reading only selected traces (auxiliary input file name)

=head2 n2

B<Type:> int    B<Default:> 0

number of traces to read (if 0, read all traces)

=head2 ns

B<Type:> int    B<Default:> 0

Number of samples. The default is taken from binary header

=head2 nsbyte

B<Type:> int    B<Default:> 0

byte number for ns in binary header

=head2 read

B<Type:> string

what to read: h - header, d - data, b - both (default)

=head2 su

B<Type:> bool    B<Values:> [y/n]

y if input is SU, n if input is SEGY

=head2 suxdr

B<Type:> bool    B<Default:> n    B<Values:> [y/n]

y, SU has XDR support.

           SU with xdr on (as downloaded), use endian=y suxdr=y

           SU with xdr off in the makefiles, use endian=n suxdr=n   

=head2 tape

B<Type:> string

input data

=head2 tfile

B<Type:> string

output trace header file (auxiliary output file name)

=head2 verb

B<Type:> bool    B<Default:> n    B<Values:> [y/n]

Verbosity flag

=head1 DIRECTORY

system/seismic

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

my $sfsegyread			= {
	_bfile					=> '',
	_endian					=> '',
	_format					=> '',
	_hfile					=> '',
	_mask					=> '',
	_n2					=> '',
	_ns					=> '',
	_nsbyte					=> '',
	_read					=> '',
	_su					=> '',
	_suxdr					=> '',
	_tape					=> '',
	_tfile					=> '',
	_verb					=> '',
	_Step					=> '',
	_note					=> '',

};

=head2 sub Step

collects switches and assembles bash instructions
by adding the program name

=cut

 sub  Step {

	$sfsegyread->{_Step}     = 'sfsegyread'.$sfsegyread->{_Step};
	return ( $sfsegyread->{_Step} );

 }


=head2 sub note

collects switches and assembles bash instructions
by adding the program name

=cut

 sub  note {

	$sfsegyread->{_note}     = 'sfsegyread'.$sfsegyread->{_note};
	return ( $sfsegyread->{_note} );

 }



=head2 sub clear

=cut

 sub clear {

		$sfsegyread->{_bfile}			= '';
		$sfsegyread->{_endian}			= '';
		$sfsegyread->{_format}			= '';
		$sfsegyread->{_hfile}			= '';
		$sfsegyread->{_mask}			= '';
		$sfsegyread->{_n2}			= '';
		$sfsegyread->{_ns}			= '';
		$sfsegyread->{_nsbyte}			= '';
		$sfsegyread->{_read}			= '';
		$sfsegyread->{_su}			= '';
		$sfsegyread->{_suxdr}			= '';
		$sfsegyread->{_tape}			= '';
		$sfsegyread->{_tfile}			= '';
		$sfsegyread->{_verb}			= '';
		$sfsegyread->{_Step}			= '';
		$sfsegyread->{_note}			= '';
 }


=head2 sub bfile 


=cut

 sub bfile {

	my ( $self,$bfile )		= @_;
	if ( $bfile ne $empty_string ) {

		$sfsegyread->{_bfile}		= $bfile;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' bfile='.$sfsegyread->{_bfile};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' bfile='.$sfsegyread->{_bfile};

	} else { 
		print("sfsegyread, bfile, missing bfile,\n");
	 }
 }


=head2 sub endian 


=cut

 sub endian {

	my ( $self,$endian )		= @_;
	if ( $endian ne $empty_string ) {

		$sfsegyread->{_endian}		= $endian;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' endian='.$sfsegyread->{_endian};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' endian='.$sfsegyread->{_endian};

	} else { 
		print("sfsegyread, endian, missing endian,\n");
	 }
 }


=head2 sub format 


=cut

 sub format {

	my ( $self,$format )		= @_;
	if ( $format ne $empty_string ) {

		$sfsegyread->{_format}		= $format;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' format='.$sfsegyread->{_format};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' format='.$sfsegyread->{_format};

	} else { 
		print("sfsegyread, format, missing format,\n");
	 }
 }


=head2 sub hfile 


=cut

 sub hfile {

	my ( $self,$hfile )		= @_;
	if ( $hfile ne $empty_string ) {

		$sfsegyread->{_hfile}		= $hfile;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' hfile='.$sfsegyread->{_hfile};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' hfile='.$sfsegyread->{_hfile};

	} else { 
		print("sfsegyread, hfile, missing hfile,\n");
	 }
 }


=head2 sub mask 


=cut

 sub mask {

	my ( $self,$mask )		= @_;
	if ( $mask ne $empty_string ) {

		$sfsegyread->{_mask}		= $mask;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' mask='.$sfsegyread->{_mask};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' mask='.$sfsegyread->{_mask};

	} else { 
		print("sfsegyread, mask, missing mask,\n");
	 }
 }


=head2 sub n2 


=cut

 sub n2 {

	my ( $self,$n2 )		= @_;
	if ( $n2 ne $empty_string ) {

		$sfsegyread->{_n2}		= $n2;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' n2='.$sfsegyread->{_n2};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' n2='.$sfsegyread->{_n2};

	} else { 
		print("sfsegyread, n2, missing n2,\n");
	 }
 }


=head2 sub ns 


=cut

 sub ns {

	my ( $self,$ns )		= @_;
	if ( $ns ne $empty_string ) {

		$sfsegyread->{_ns}		= $ns;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' ns='.$sfsegyread->{_ns};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' ns='.$sfsegyread->{_ns};

	} else { 
		print("sfsegyread, ns, missing ns,\n");
	 }
 }


=head2 sub nsbyte 


=cut

 sub nsbyte {

	my ( $self,$nsbyte )		= @_;
	if ( $nsbyte ne $empty_string ) {

		$sfsegyread->{_nsbyte}		= $nsbyte;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' nsbyte='.$sfsegyread->{_nsbyte};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' nsbyte='.$sfsegyread->{_nsbyte};

	} else { 
		print("sfsegyread, nsbyte, missing nsbyte,\n");
	 }
 }


=head2 sub read 


=cut

 sub read {

	my ( $self,$read )		= @_;
	if ( $read ne $empty_string ) {

		$sfsegyread->{_read}		= $read;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' read='.$sfsegyread->{_read};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' read='.$sfsegyread->{_read};

	} else { 
		print("sfsegyread, read, missing read,\n");
	 }
 }


=head2 sub su 


=cut

 sub su {

	my ( $self,$su )		= @_;
	if ( $su ne $empty_string ) {

		$sfsegyread->{_su}		= $su;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' su='.$sfsegyread->{_su};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' su='.$sfsegyread->{_su};

	} else { 
		print("sfsegyread, su, missing su,\n");
	 }
 }


=head2 sub suxdr 


=cut

 sub suxdr {

	my ( $self,$suxdr )		= @_;
	if ( $suxdr ne $empty_string ) {

		$sfsegyread->{_suxdr}		= $suxdr;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' suxdr='.$sfsegyread->{_suxdr};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' suxdr='.$sfsegyread->{_suxdr};

	} else { 
		print("sfsegyread, suxdr, missing suxdr,\n");
	 }
 }


=head2 sub tape 


=cut

 sub tape {

	my ( $self,$tape )		= @_;
	if ( $tape ne $empty_string ) {

		$sfsegyread->{_tape}		= $tape;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' tape='.$sfsegyread->{_tape};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' tape='.$sfsegyread->{_tape};

	} else { 
		print("sfsegyread, tape, missing tape,\n");
	 }
 }


=head2 sub tfile 


=cut

 sub tfile {

	my ( $self,$tfile )		= @_;
	if ( $tfile ne $empty_string ) {

		$sfsegyread->{_tfile}		= $tfile;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' tfile='.$sfsegyread->{_tfile};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' tfile='.$sfsegyread->{_tfile};

	} else { 
		print("sfsegyread, tfile, missing tfile,\n");
	 }
 }


=head2 sub verb 


=cut

 sub verb {

	my ( $self,$verb )		= @_;
	if ( $verb ne $empty_string ) {

		$sfsegyread->{_verb}		= $verb;
		$sfsegyread->{_note}		= $sfsegyread->{_note}.' verb='.$sfsegyread->{_verb};
		$sfsegyread->{_Step}		= $sfsegyread->{_Step}.' verb='.$sfsegyread->{_verb};

	} else { 
		print("sfsegyread, verb, missing verb,\n");
	 }
 }


=head2 sub get_max_index

max index = number of input variables -1
 
=cut
 
sub get_max_index {
 	  my ($self) = @_;
    my $max_index = 36;

    return($max_index);
}
 
 
1;