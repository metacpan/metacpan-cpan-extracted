package App::SeismicUnixGui::sunix::plot::sfimage;

=encoding utf8

=head1 NAME

sfimage - X IMAGE plot of a uniformly-sampled function f(x1,x2).

=head1 SYNOPSIS

    sfimage < in.rsf curve= npair= curvecolor= curvecolor= ncurve=0 ncurvecolor=0 clip= clip= perc=100.0 balance=n bclip= bperc=perc wclip= wperc=100.0-perc verbose=y blockinterp=n legend=n blank=0.0f xbox=50 ybox=50 wbox=550 hbox=700 lwidth=16 lheight=hbox/3 lx=3 ly=(hbox-lheight)/3 x1beg=x1min x1end=x1max d1num=0.0 f1num=x1min n1tic=1 x2beg=x2min x2end=x2max d2num=0.0 f2num=0.0 n2tic=1 labelsize=18.0 titlesize=24.0 mpicks= cmap= units= legendfont= grid1= label1= grid2= label2= labelfont= title= titlefont= style= titlecolor= labelcolor= gridcolor= windowtitle=

=head1 COMMENTS

X Functionality:							

Button 1	Zoom with rubberband box				

Button 2	Show mouse (x1,x2) coordinates while pressed		

q or Q key	Quit							

s key		Save current mouse (x1,x2) location to file		

a or page up keys		enhance clipping by 10%			

c or page down keys		reduce clipping by 10%			

up,down,left,right keys	move zoom window by half width/height	

i or +(keypad) 		zoom in by factor 2 			

o or -(keypad) 		zoom out by factor 2 			

... change colormap interactively					

r	     install next RGB - colormap				

R	     install previous RGB - colormap				

h	     install next HSV - colormap				

H	     install previous HSV - colormap				

H	     install previous HSV - colormap				

(Move mouse cursor out and back into window for r,R,h,H to take effect)

=head1 PARAMETERS

=head2 balance

B<Type:> bool    B<Default:> n    B<Values:> [y/n]

if false, determine bclip & wclip individually;

	   else set them to the same abs value 

=head2 bclip

B<Type:> float

=head2 blank

B<Type:> float    B<Default:> 0.0f

portion of the lower range to blank out

=head2 blockinterp

B<Type:> bool    B<Default:> n    B<Values:> [y/n]

whether to use block interpolation

=head2 bperc

B<Type:> float    B<Default:> perc

percentile for determining black clip value

=head2 clip

B<Type:> float

=head2 cmap

B<Type:> string

colormap specification (hsv# or rgb#)

=head2 curve

B<Type:> strings

file(s) containing points to draw curve(s)  [curve]

=head2 curvecolor

B<Type:> strings

color(s) for curve(s)  [ncurvecolor]

=head2 d1num

B<Type:> float    B<Default:> 0.0

numbered tic interval on axis 1 (0.0 for automatic)

=head2 d2num

B<Type:> float    B<Default:> 0.0

numbered tic interval on axis 2 (0.0 for automatic)

=head2 f1num

B<Type:> float    B<Default:> x1min

first numbered tic on axis 1 (used if d1num not 0.0)

=head2 f2num

B<Type:> float    B<Default:> 0.0

first numbered tic on axis 2 (used if d2num not 0.0)

=head2 grid1

B<Type:> string

grid lines on axis 1 (none, dot, dash, or solid)

=head2 grid2

B<Type:> string

grid lines on axis 2 (none, dot, dash, or solid)

=head2 gridcolor

B<Type:> string

color for grid lines

=head2 hbox

B<Type:> int    B<Default:> 700

height in pixels of window

=head2 label1

B<Type:> string

label on axis 1

=head2 label2

B<Type:> string

label on axis 2

=head2 labelcolor

B<Type:> string

color for axes labels

=head2 labelfont

B<Type:> string

font name for axes labels

=head2 labelsize

B<Type:> float    B<Default:> 18.0

=head2 legend

B<Type:> bool    B<Default:> n    B<Values:> [y/n]

if display the color scale

=head2 legendfont

B<Type:> string

font name for legend

=head2 lheight

B<Type:> int    B<Default:> hbox/3

colorscale (legend) height in pixels

=head2 lwidth

B<Type:> int    B<Default:> 16

colorscale (legend) width in pixels

=head2 lx

B<Type:> int    B<Default:> 3

colorscale (legend) x-position in pixels

=head2 ly

B<Type:> int    B<Default:> (hbox-lheight)/3

colorscale (legend) y-position in pixels

=head2 mpicks

B<Type:> string

file to save mouse picks

=head2 n1tic

B<Type:> int    B<Default:> 1

number of tics per numbered tic on axis 1

=head2 n2tic

B<Type:> int    B<Default:> 1

number of tics per numbered tic on axis 2

=head2 ncurve

B<Type:> int    B<Default:> 0

number of curves to draw

=head2 ncurvecolor

B<Type:> int    B<Default:> 0

number of curve colors

=head2 npair

B<Type:> ints

number(s) of pairs in each curve file  [curve]

=head2 perc

B<Type:> float    B<Default:> 100.0

percentile used to determine clip

=head2 style

B<Type:> string

normal (axis 1 horizontal, axis 2 vertical)

	or  seismic (axis 1 vertical, axis 2 horizontal) 

=head2 title

B<Type:> string

title of plot

=head2 titlecolor

B<Type:> string

color for title

=head2 titlefont

B<Type:> string

font name for title

=head2 titlesize

B<Type:> float    B<Default:> 24.0

=head2 units

B<Type:> string

unit label for legend

=head2 verbose

B<Type:> bool    B<Default:> y    B<Values:> [y/n]

verbose mode

=head2 wbox

B<Type:> int    B<Default:> 550

width in pixels of window

=head2 wclip

B<Type:> float

=head2 windowtitle

B<Type:> string

title on window

=head2 wperc

B<Type:> float    B<Default:> 100.0-perc

percentile for determining white clip value

=head2 x1beg

B<Type:> float    B<Default:> x1min

value at which axis 1 begins

=head2 x1end

B<Type:> float    B<Default:> x1max

value at which axis 1 ends

=head2 x2beg

B<Type:> float    B<Default:> x2min

value at which axis 2 begins

=head2 x2end

B<Type:> float    B<Default:> x2max

value at which axis 2 ends

=head2 xbox

B<Type:> int    B<Default:> 50

x in pixels of upper left corner of window

=head2 ybox

B<Type:> int    B<Default:> 50

y in pixels of upper left corner of window

=head1 DIRECTORY

su/plot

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

my $sfimage			= {
	_balance					=> '',
	_bclip					=> '',
	_blank					=> '',
	_blockinterp					=> '',
	_bperc					=> '',
	_clip					=> '',
	_cmap					=> '',
	_curve					=> '',
	_curvecolor					=> '',
	_d1num					=> '',
	_d2num					=> '',
	_f1num					=> '',
	_f2num					=> '',
	_grid1					=> '',
	_grid2					=> '',
	_gridcolor					=> '',
	_hbox					=> '',
	_label1					=> '',
	_label2					=> '',
	_labelcolor					=> '',
	_labelfont					=> '',
	_labelsize					=> '',
	_legend					=> '',
	_legendfont					=> '',
	_lheight					=> '',
	_lwidth					=> '',
	_lx					=> '',
	_ly					=> '',
	_mpicks					=> '',
	_n1tic					=> '',
	_n2tic					=> '',
	_ncurve					=> '',
	_ncurvecolor					=> '',
	_npair					=> '',
	_perc					=> '',
	_style					=> '',
	_title					=> '',
	_titlecolor					=> '',
	_titlefont					=> '',
	_titlesize					=> '',
	_units					=> '',
	_verbose					=> '',
	_wbox					=> '',
	_wclip					=> '',
	_windowtitle					=> '',
	_wperc					=> '',
	_x1beg					=> '',
	_x1end					=> '',
	_x2beg					=> '',
	_x2end					=> '',
	_xbox					=> '',
	_ybox					=> '',
	_Step					=> '',
	_note					=> '',

};

=head2 sub Step

collects switches and assembles bash instructions
by adding the program name

=cut

 sub  Step {

	$sfimage->{_Step}     = 'sfimage'.$sfimage->{_Step};
	return ( $sfimage->{_Step} );

 }


=head2 sub note

collects switches and assembles bash instructions
by adding the program name

=cut

 sub  note {

	$sfimage->{_note}     = 'sfimage'.$sfimage->{_note};
	return ( $sfimage->{_note} );

 }



=head2 sub clear

=cut

 sub clear {

		$sfimage->{_balance}			= '';
		$sfimage->{_bclip}			= '';
		$sfimage->{_blank}			= '';
		$sfimage->{_blockinterp}			= '';
		$sfimage->{_bperc}			= '';
		$sfimage->{_clip}			= '';
		$sfimage->{_cmap}			= '';
		$sfimage->{_curve}			= '';
		$sfimage->{_curvecolor}			= '';
		$sfimage->{_d1num}			= '';
		$sfimage->{_d2num}			= '';
		$sfimage->{_f1num}			= '';
		$sfimage->{_f2num}			= '';
		$sfimage->{_grid1}			= '';
		$sfimage->{_grid2}			= '';
		$sfimage->{_gridcolor}			= '';
		$sfimage->{_hbox}			= '';
		$sfimage->{_label1}			= '';
		$sfimage->{_label2}			= '';
		$sfimage->{_labelcolor}			= '';
		$sfimage->{_labelfont}			= '';
		$sfimage->{_labelsize}			= '';
		$sfimage->{_legend}			= '';
		$sfimage->{_legendfont}			= '';
		$sfimage->{_lheight}			= '';
		$sfimage->{_lwidth}			= '';
		$sfimage->{_lx}			= '';
		$sfimage->{_ly}			= '';
		$sfimage->{_mpicks}			= '';
		$sfimage->{_n1tic}			= '';
		$sfimage->{_n2tic}			= '';
		$sfimage->{_ncurve}			= '';
		$sfimage->{_ncurvecolor}			= '';
		$sfimage->{_npair}			= '';
		$sfimage->{_perc}			= '';
		$sfimage->{_style}			= '';
		$sfimage->{_title}			= '';
		$sfimage->{_titlecolor}			= '';
		$sfimage->{_titlefont}			= '';
		$sfimage->{_titlesize}			= '';
		$sfimage->{_units}			= '';
		$sfimage->{_verbose}			= '';
		$sfimage->{_wbox}			= '';
		$sfimage->{_wclip}			= '';
		$sfimage->{_windowtitle}			= '';
		$sfimage->{_wperc}			= '';
		$sfimage->{_x1beg}			= '';
		$sfimage->{_x1end}			= '';
		$sfimage->{_x2beg}			= '';
		$sfimage->{_x2end}			= '';
		$sfimage->{_xbox}			= '';
		$sfimage->{_ybox}			= '';
		$sfimage->{_Step}			= '';
		$sfimage->{_note}			= '';
 }


=head2 sub balance 


=cut

 sub balance {

	my ( $self,$balance )		= @_;
	if ( $balance ne $empty_string ) {

		$sfimage->{_balance}		= $balance;
		$sfimage->{_note}		= $sfimage->{_note}.' balance='.$sfimage->{_balance};
		$sfimage->{_Step}		= $sfimage->{_Step}.' balance='.$sfimage->{_balance};

	} else { 
		print("sfimage, balance, missing balance,\n");
	 }
 }


=head2 sub bclip 


=cut

 sub bclip {

	my ( $self,$bclip )		= @_;
	if ( $bclip ne $empty_string ) {

		$sfimage->{_bclip}		= $bclip;
		$sfimage->{_note}		= $sfimage->{_note}.' bclip='.$sfimage->{_bclip};
		$sfimage->{_Step}		= $sfimage->{_Step}.' bclip='.$sfimage->{_bclip};

	} else { 
		print("sfimage, bclip, missing bclip,\n");
	 }
 }


=head2 sub blank 


=cut

 sub blank {

	my ( $self,$blank )		= @_;
	if ( $blank ne $empty_string ) {

		$sfimage->{_blank}		= $blank;
		$sfimage->{_note}		= $sfimage->{_note}.' blank='.$sfimage->{_blank};
		$sfimage->{_Step}		= $sfimage->{_Step}.' blank='.$sfimage->{_blank};

	} else { 
		print("sfimage, blank, missing blank,\n");
	 }
 }


=head2 sub blockinterp 


=cut

 sub blockinterp {

	my ( $self,$blockinterp )		= @_;
	if ( $blockinterp ne $empty_string ) {

		$sfimage->{_blockinterp}		= $blockinterp;
		$sfimage->{_note}		= $sfimage->{_note}.' blockinterp='.$sfimage->{_blockinterp};
		$sfimage->{_Step}		= $sfimage->{_Step}.' blockinterp='.$sfimage->{_blockinterp};

	} else { 
		print("sfimage, blockinterp, missing blockinterp,\n");
	 }
 }


=head2 sub bperc 


=cut

 sub bperc {

	my ( $self,$bperc )		= @_;
	if ( $bperc ne $empty_string ) {

		$sfimage->{_bperc}		= $bperc;
		$sfimage->{_note}		= $sfimage->{_note}.' bperc='.$sfimage->{_bperc};
		$sfimage->{_Step}		= $sfimage->{_Step}.' bperc='.$sfimage->{_bperc};

	} else { 
		print("sfimage, bperc, missing bperc,\n");
	 }
 }


=head2 sub clip 


=cut

 sub clip {

	my ( $self,$clip )		= @_;
	if ( $clip ne $empty_string ) {

		$sfimage->{_clip}		= $clip;
		$sfimage->{_note}		= $sfimage->{_note}.' clip='.$sfimage->{_clip};
		$sfimage->{_Step}		= $sfimage->{_Step}.' clip='.$sfimage->{_clip};

	} else { 
		print("sfimage, clip, missing clip,\n");
	 }
 }


=head2 sub cmap 


=cut

 sub cmap {

	my ( $self,$cmap )		= @_;
	if ( $cmap ne $empty_string ) {

		$sfimage->{_cmap}		= $cmap;
		$sfimage->{_note}		= $sfimage->{_note}.' cmap='.$sfimage->{_cmap};
		$sfimage->{_Step}		= $sfimage->{_Step}.' cmap='.$sfimage->{_cmap};

	} else { 
		print("sfimage, cmap, missing cmap,\n");
	 }
 }


=head2 sub curve 


=cut

 sub curve {

	my ( $self,$curve )		= @_;
	if ( $curve ne $empty_string ) {

		$sfimage->{_curve}		= $curve;
		$sfimage->{_note}		= $sfimage->{_note}.' curve='.$sfimage->{_curve};
		$sfimage->{_Step}		= $sfimage->{_Step}.' curve='.$sfimage->{_curve};

	} else { 
		print("sfimage, curve, missing curve,\n");
	 }
 }


=head2 sub curvecolor 


=cut

 sub curvecolor {

	my ( $self,$curvecolor )		= @_;
	if ( $curvecolor ne $empty_string ) {

		$sfimage->{_curvecolor}		= $curvecolor;
		$sfimage->{_note}		= $sfimage->{_note}.' curvecolor='.$sfimage->{_curvecolor};
		$sfimage->{_Step}		= $sfimage->{_Step}.' curvecolor='.$sfimage->{_curvecolor};

	} else { 
		print("sfimage, curvecolor, missing curvecolor,\n");
	 }
 }


=head2 sub d1num 


=cut

 sub d1num {

	my ( $self,$d1num )		= @_;
	if ( $d1num ne $empty_string ) {

		$sfimage->{_d1num}		= $d1num;
		$sfimage->{_note}		= $sfimage->{_note}.' d1num='.$sfimage->{_d1num};
		$sfimage->{_Step}		= $sfimage->{_Step}.' d1num='.$sfimage->{_d1num};

	} else { 
		print("sfimage, d1num, missing d1num,\n");
	 }
 }


=head2 sub d2num 


=cut

 sub d2num {

	my ( $self,$d2num )		= @_;
	if ( $d2num ne $empty_string ) {

		$sfimage->{_d2num}		= $d2num;
		$sfimage->{_note}		= $sfimage->{_note}.' d2num='.$sfimage->{_d2num};
		$sfimage->{_Step}		= $sfimage->{_Step}.' d2num='.$sfimage->{_d2num};

	} else { 
		print("sfimage, d2num, missing d2num,\n");
	 }
 }


=head2 sub f1num 


=cut

 sub f1num {

	my ( $self,$f1num )		= @_;
	if ( $f1num ne $empty_string ) {

		$sfimage->{_f1num}		= $f1num;
		$sfimage->{_note}		= $sfimage->{_note}.' f1num='.$sfimage->{_f1num};
		$sfimage->{_Step}		= $sfimage->{_Step}.' f1num='.$sfimage->{_f1num};

	} else { 
		print("sfimage, f1num, missing f1num,\n");
	 }
 }


=head2 sub f2num 


=cut

 sub f2num {

	my ( $self,$f2num )		= @_;
	if ( $f2num ne $empty_string ) {

		$sfimage->{_f2num}		= $f2num;
		$sfimage->{_note}		= $sfimage->{_note}.' f2num='.$sfimage->{_f2num};
		$sfimage->{_Step}		= $sfimage->{_Step}.' f2num='.$sfimage->{_f2num};

	} else { 
		print("sfimage, f2num, missing f2num,\n");
	 }
 }


=head2 sub grid1 


=cut

 sub grid1 {

	my ( $self,$grid1 )		= @_;
	if ( $grid1 ne $empty_string ) {

		$sfimage->{_grid1}		= $grid1;
		$sfimage->{_note}		= $sfimage->{_note}.' grid1='.$sfimage->{_grid1};
		$sfimage->{_Step}		= $sfimage->{_Step}.' grid1='.$sfimage->{_grid1};

	} else { 
		print("sfimage, grid1, missing grid1,\n");
	 }
 }


=head2 sub grid2 


=cut

 sub grid2 {

	my ( $self,$grid2 )		= @_;
	if ( $grid2 ne $empty_string ) {

		$sfimage->{_grid2}		= $grid2;
		$sfimage->{_note}		= $sfimage->{_note}.' grid2='.$sfimage->{_grid2};
		$sfimage->{_Step}		= $sfimage->{_Step}.' grid2='.$sfimage->{_grid2};

	} else { 
		print("sfimage, grid2, missing grid2,\n");
	 }
 }


=head2 sub gridcolor 


=cut

 sub gridcolor {

	my ( $self,$gridcolor )		= @_;
	if ( $gridcolor ne $empty_string ) {

		$sfimage->{_gridcolor}		= $gridcolor;
		$sfimage->{_note}		= $sfimage->{_note}.' gridcolor='.$sfimage->{_gridcolor};
		$sfimage->{_Step}		= $sfimage->{_Step}.' gridcolor='.$sfimage->{_gridcolor};

	} else { 
		print("sfimage, gridcolor, missing gridcolor,\n");
	 }
 }


=head2 sub hbox 


=cut

 sub hbox {

	my ( $self,$hbox )		= @_;
	if ( $hbox ne $empty_string ) {

		$sfimage->{_hbox}		= $hbox;
		$sfimage->{_note}		= $sfimage->{_note}.' hbox='.$sfimage->{_hbox};
		$sfimage->{_Step}		= $sfimage->{_Step}.' hbox='.$sfimage->{_hbox};

	} else { 
		print("sfimage, hbox, missing hbox,\n");
	 }
 }


=head2 sub label1 


=cut

 sub label1 {

	my ( $self,$label1 )		= @_;
	if ( $label1 ne $empty_string ) {

		$sfimage->{_label1}		= $label1;
		$sfimage->{_note}		= $sfimage->{_note}.' label1='.$sfimage->{_label1};
		$sfimage->{_Step}		= $sfimage->{_Step}.' label1='.$sfimage->{_label1};

	} else { 
		print("sfimage, label1, missing label1,\n");
	 }
 }


=head2 sub label2 


=cut

 sub label2 {

	my ( $self,$label2 )		= @_;
	if ( $label2 ne $empty_string ) {

		$sfimage->{_label2}		= $label2;
		$sfimage->{_note}		= $sfimage->{_note}.' label2='.$sfimage->{_label2};
		$sfimage->{_Step}		= $sfimage->{_Step}.' label2='.$sfimage->{_label2};

	} else { 
		print("sfimage, label2, missing label2,\n");
	 }
 }


=head2 sub labelcolor 


=cut

 sub labelcolor {

	my ( $self,$labelcolor )		= @_;
	if ( $labelcolor ne $empty_string ) {

		$sfimage->{_labelcolor}		= $labelcolor;
		$sfimage->{_note}		= $sfimage->{_note}.' labelcolor='.$sfimage->{_labelcolor};
		$sfimage->{_Step}		= $sfimage->{_Step}.' labelcolor='.$sfimage->{_labelcolor};

	} else { 
		print("sfimage, labelcolor, missing labelcolor,\n");
	 }
 }


=head2 sub labelfont 


=cut

 sub labelfont {

	my ( $self,$labelfont )		= @_;
	if ( $labelfont ne $empty_string ) {

		$sfimage->{_labelfont}		= $labelfont;
		$sfimage->{_note}		= $sfimage->{_note}.' labelfont='.$sfimage->{_labelfont};
		$sfimage->{_Step}		= $sfimage->{_Step}.' labelfont='.$sfimage->{_labelfont};

	} else { 
		print("sfimage, labelfont, missing labelfont,\n");
	 }
 }


=head2 sub labelsize 


=cut

 sub labelsize {

	my ( $self,$labelsize )		= @_;
	if ( $labelsize ne $empty_string ) {

		$sfimage->{_labelsize}		= $labelsize;
		$sfimage->{_note}		= $sfimage->{_note}.' labelsize='.$sfimage->{_labelsize};
		$sfimage->{_Step}		= $sfimage->{_Step}.' labelsize='.$sfimage->{_labelsize};

	} else { 
		print("sfimage, labelsize, missing labelsize,\n");
	 }
 }


=head2 sub legend 


=cut

 sub legend {

	my ( $self,$legend )		= @_;
	if ( $legend ne $empty_string ) {

		$sfimage->{_legend}		= $legend;
		$sfimage->{_note}		= $sfimage->{_note}.' legend='.$sfimage->{_legend};
		$sfimage->{_Step}		= $sfimage->{_Step}.' legend='.$sfimage->{_legend};

	} else { 
		print("sfimage, legend, missing legend,\n");
	 }
 }


=head2 sub legendfont 


=cut

 sub legendfont {

	my ( $self,$legendfont )		= @_;
	if ( $legendfont ne $empty_string ) {

		$sfimage->{_legendfont}		= $legendfont;
		$sfimage->{_note}		= $sfimage->{_note}.' legendfont='.$sfimage->{_legendfont};
		$sfimage->{_Step}		= $sfimage->{_Step}.' legendfont='.$sfimage->{_legendfont};

	} else { 
		print("sfimage, legendfont, missing legendfont,\n");
	 }
 }


=head2 sub lheight 


=cut

 sub lheight {

	my ( $self,$lheight )		= @_;
	if ( $lheight ne $empty_string ) {

		$sfimage->{_lheight}		= $lheight;
		$sfimage->{_note}		= $sfimage->{_note}.' lheight='.$sfimage->{_lheight};
		$sfimage->{_Step}		= $sfimage->{_Step}.' lheight='.$sfimage->{_lheight};

	} else { 
		print("sfimage, lheight, missing lheight,\n");
	 }
 }


=head2 sub lwidth 


=cut

 sub lwidth {

	my ( $self,$lwidth )		= @_;
	if ( $lwidth ne $empty_string ) {

		$sfimage->{_lwidth}		= $lwidth;
		$sfimage->{_note}		= $sfimage->{_note}.' lwidth='.$sfimage->{_lwidth};
		$sfimage->{_Step}		= $sfimage->{_Step}.' lwidth='.$sfimage->{_lwidth};

	} else { 
		print("sfimage, lwidth, missing lwidth,\n");
	 }
 }


=head2 sub lx 


=cut

 sub lx {

	my ( $self,$lx )		= @_;
	if ( $lx ne $empty_string ) {

		$sfimage->{_lx}		= $lx;
		$sfimage->{_note}		= $sfimage->{_note}.' lx='.$sfimage->{_lx};
		$sfimage->{_Step}		= $sfimage->{_Step}.' lx='.$sfimage->{_lx};

	} else { 
		print("sfimage, lx, missing lx,\n");
	 }
 }


=head2 sub ly 


=cut

 sub ly {

	my ( $self,$ly )		= @_;
	if ( $ly ne $empty_string ) {

		$sfimage->{_ly}		= $ly;
		$sfimage->{_note}		= $sfimage->{_note}.' ly='.$sfimage->{_ly};
		$sfimage->{_Step}		= $sfimage->{_Step}.' ly='.$sfimage->{_ly};

	} else { 
		print("sfimage, ly, missing ly,\n");
	 }
 }


=head2 sub mpicks 


=cut

 sub mpicks {

	my ( $self,$mpicks )		= @_;
	if ( $mpicks ne $empty_string ) {

		$sfimage->{_mpicks}		= $mpicks;
		$sfimage->{_note}		= $sfimage->{_note}.' mpicks='.$sfimage->{_mpicks};
		$sfimage->{_Step}		= $sfimage->{_Step}.' mpicks='.$sfimage->{_mpicks};

	} else { 
		print("sfimage, mpicks, missing mpicks,\n");
	 }
 }


=head2 sub n1tic 


=cut

 sub n1tic {

	my ( $self,$n1tic )		= @_;
	if ( $n1tic ne $empty_string ) {

		$sfimage->{_n1tic}		= $n1tic;
		$sfimage->{_note}		= $sfimage->{_note}.' n1tic='.$sfimage->{_n1tic};
		$sfimage->{_Step}		= $sfimage->{_Step}.' n1tic='.$sfimage->{_n1tic};

	} else { 
		print("sfimage, n1tic, missing n1tic,\n");
	 }
 }


=head2 sub n2tic 


=cut

 sub n2tic {

	my ( $self,$n2tic )		= @_;
	if ( $n2tic ne $empty_string ) {

		$sfimage->{_n2tic}		= $n2tic;
		$sfimage->{_note}		= $sfimage->{_note}.' n2tic='.$sfimage->{_n2tic};
		$sfimage->{_Step}		= $sfimage->{_Step}.' n2tic='.$sfimage->{_n2tic};

	} else { 
		print("sfimage, n2tic, missing n2tic,\n");
	 }
 }


=head2 sub ncurve 


=cut

 sub ncurve {

	my ( $self,$ncurve )		= @_;
	if ( $ncurve ne $empty_string ) {

		$sfimage->{_ncurve}		= $ncurve;
		$sfimage->{_note}		= $sfimage->{_note}.' ncurve='.$sfimage->{_ncurve};
		$sfimage->{_Step}		= $sfimage->{_Step}.' ncurve='.$sfimage->{_ncurve};

	} else { 
		print("sfimage, ncurve, missing ncurve,\n");
	 }
 }


=head2 sub ncurvecolor 


=cut

 sub ncurvecolor {

	my ( $self,$ncurvecolor )		= @_;
	if ( $ncurvecolor ne $empty_string ) {

		$sfimage->{_ncurvecolor}		= $ncurvecolor;
		$sfimage->{_note}		= $sfimage->{_note}.' ncurvecolor='.$sfimage->{_ncurvecolor};
		$sfimage->{_Step}		= $sfimage->{_Step}.' ncurvecolor='.$sfimage->{_ncurvecolor};

	} else { 
		print("sfimage, ncurvecolor, missing ncurvecolor,\n");
	 }
 }


=head2 sub npair 


=cut

 sub npair {

	my ( $self,$npair )		= @_;
	if ( $npair ne $empty_string ) {

		$sfimage->{_npair}		= $npair;
		$sfimage->{_note}		= $sfimage->{_note}.' npair='.$sfimage->{_npair};
		$sfimage->{_Step}		= $sfimage->{_Step}.' npair='.$sfimage->{_npair};

	} else { 
		print("sfimage, npair, missing npair,\n");
	 }
 }


=head2 sub perc 


=cut

 sub perc {

	my ( $self,$perc )		= @_;
	if ( $perc ne $empty_string ) {

		$sfimage->{_perc}		= $perc;
		$sfimage->{_note}		= $sfimage->{_note}.' perc='.$sfimage->{_perc};
		$sfimage->{_Step}		= $sfimage->{_Step}.' perc='.$sfimage->{_perc};

	} else { 
		print("sfimage, perc, missing perc,\n");
	 }
 }


=head2 sub style 


=cut

 sub style {

	my ( $self,$style )		= @_;
	if ( $style ne $empty_string ) {

		$sfimage->{_style}		= $style;
		$sfimage->{_note}		= $sfimage->{_note}.' style='.$sfimage->{_style};
		$sfimage->{_Step}		= $sfimage->{_Step}.' style='.$sfimage->{_style};

	} else { 
		print("sfimage, style, missing style,\n");
	 }
 }


=head2 sub title 


=cut

 sub title {

	my ( $self,$title )		= @_;
	if ( $title ne $empty_string ) {

		$sfimage->{_title}		= $title;
		$sfimage->{_note}		= $sfimage->{_note}.' title='.$sfimage->{_title};
		$sfimage->{_Step}		= $sfimage->{_Step}.' title='.$sfimage->{_title};

	} else { 
		print("sfimage, title, missing title,\n");
	 }
 }


=head2 sub titlecolor 


=cut

 sub titlecolor {

	my ( $self,$titlecolor )		= @_;
	if ( $titlecolor ne $empty_string ) {

		$sfimage->{_titlecolor}		= $titlecolor;
		$sfimage->{_note}		= $sfimage->{_note}.' titlecolor='.$sfimage->{_titlecolor};
		$sfimage->{_Step}		= $sfimage->{_Step}.' titlecolor='.$sfimage->{_titlecolor};

	} else { 
		print("sfimage, titlecolor, missing titlecolor,\n");
	 }
 }


=head2 sub titlefont 


=cut

 sub titlefont {

	my ( $self,$titlefont )		= @_;
	if ( $titlefont ne $empty_string ) {

		$sfimage->{_titlefont}		= $titlefont;
		$sfimage->{_note}		= $sfimage->{_note}.' titlefont='.$sfimage->{_titlefont};
		$sfimage->{_Step}		= $sfimage->{_Step}.' titlefont='.$sfimage->{_titlefont};

	} else { 
		print("sfimage, titlefont, missing titlefont,\n");
	 }
 }


=head2 sub titlesize 


=cut

 sub titlesize {

	my ( $self,$titlesize )		= @_;
	if ( $titlesize ne $empty_string ) {

		$sfimage->{_titlesize}		= $titlesize;
		$sfimage->{_note}		= $sfimage->{_note}.' titlesize='.$sfimage->{_titlesize};
		$sfimage->{_Step}		= $sfimage->{_Step}.' titlesize='.$sfimage->{_titlesize};

	} else { 
		print("sfimage, titlesize, missing titlesize,\n");
	 }
 }


=head2 sub units 


=cut

 sub units {

	my ( $self,$units )		= @_;
	if ( $units ne $empty_string ) {

		$sfimage->{_units}		= $units;
		$sfimage->{_note}		= $sfimage->{_note}.' units='.$sfimage->{_units};
		$sfimage->{_Step}		= $sfimage->{_Step}.' units='.$sfimage->{_units};

	} else { 
		print("sfimage, units, missing units,\n");
	 }
 }


=head2 sub verbose 


=cut

 sub verbose {

	my ( $self,$verbose )		= @_;
	if ( $verbose ne $empty_string ) {

		$sfimage->{_verbose}		= $verbose;
		$sfimage->{_note}		= $sfimage->{_note}.' verbose='.$sfimage->{_verbose};
		$sfimage->{_Step}		= $sfimage->{_Step}.' verbose='.$sfimage->{_verbose};

	} else { 
		print("sfimage, verbose, missing verbose,\n");
	 }
 }


=head2 sub wbox 


=cut

 sub wbox {

	my ( $self,$wbox )		= @_;
	if ( $wbox ne $empty_string ) {

		$sfimage->{_wbox}		= $wbox;
		$sfimage->{_note}		= $sfimage->{_note}.' wbox='.$sfimage->{_wbox};
		$sfimage->{_Step}		= $sfimage->{_Step}.' wbox='.$sfimage->{_wbox};

	} else { 
		print("sfimage, wbox, missing wbox,\n");
	 }
 }


=head2 sub wclip 


=cut

 sub wclip {

	my ( $self,$wclip )		= @_;
	if ( $wclip ne $empty_string ) {

		$sfimage->{_wclip}		= $wclip;
		$sfimage->{_note}		= $sfimage->{_note}.' wclip='.$sfimage->{_wclip};
		$sfimage->{_Step}		= $sfimage->{_Step}.' wclip='.$sfimage->{_wclip};

	} else { 
		print("sfimage, wclip, missing wclip,\n");
	 }
 }


=head2 sub windowtitle 


=cut

 sub windowtitle {

	my ( $self,$windowtitle )		= @_;
	if ( $windowtitle ne $empty_string ) {

		$sfimage->{_windowtitle}		= $windowtitle;
		$sfimage->{_note}		= $sfimage->{_note}.' windowtitle='.$sfimage->{_windowtitle};
		$sfimage->{_Step}		= $sfimage->{_Step}.' windowtitle='.$sfimage->{_windowtitle};

	} else { 
		print("sfimage, windowtitle, missing windowtitle,\n");
	 }
 }


=head2 sub wperc 


=cut

 sub wperc {

	my ( $self,$wperc )		= @_;
	if ( $wperc ne $empty_string ) {

		$sfimage->{_wperc}		= $wperc;
		$sfimage->{_note}		= $sfimage->{_note}.' wperc='.$sfimage->{_wperc};
		$sfimage->{_Step}		= $sfimage->{_Step}.' wperc='.$sfimage->{_wperc};

	} else { 
		print("sfimage, wperc, missing wperc,\n");
	 }
 }


=head2 sub x1beg 


=cut

 sub x1beg {

	my ( $self,$x1beg )		= @_;
	if ( $x1beg ne $empty_string ) {

		$sfimage->{_x1beg}		= $x1beg;
		$sfimage->{_note}		= $sfimage->{_note}.' x1beg='.$sfimage->{_x1beg};
		$sfimage->{_Step}		= $sfimage->{_Step}.' x1beg='.$sfimage->{_x1beg};

	} else { 
		print("sfimage, x1beg, missing x1beg,\n");
	 }
 }


=head2 sub x1end 


=cut

 sub x1end {

	my ( $self,$x1end )		= @_;
	if ( $x1end ne $empty_string ) {

		$sfimage->{_x1end}		= $x1end;
		$sfimage->{_note}		= $sfimage->{_note}.' x1end='.$sfimage->{_x1end};
		$sfimage->{_Step}		= $sfimage->{_Step}.' x1end='.$sfimage->{_x1end};

	} else { 
		print("sfimage, x1end, missing x1end,\n");
	 }
 }


=head2 sub x2beg 


=cut

 sub x2beg {

	my ( $self,$x2beg )		= @_;
	if ( $x2beg ne $empty_string ) {

		$sfimage->{_x2beg}		= $x2beg;
		$sfimage->{_note}		= $sfimage->{_note}.' x2beg='.$sfimage->{_x2beg};
		$sfimage->{_Step}		= $sfimage->{_Step}.' x2beg='.$sfimage->{_x2beg};

	} else { 
		print("sfimage, x2beg, missing x2beg,\n");
	 }
 }


=head2 sub x2end 


=cut

 sub x2end {

	my ( $self,$x2end )		= @_;
	if ( $x2end ne $empty_string ) {

		$sfimage->{_x2end}		= $x2end;
		$sfimage->{_note}		= $sfimage->{_note}.' x2end='.$sfimage->{_x2end};
		$sfimage->{_Step}		= $sfimage->{_Step}.' x2end='.$sfimage->{_x2end};

	} else { 
		print("sfimage, x2end, missing x2end,\n");
	 }
 }


=head2 sub xbox 


=cut

 sub xbox {

	my ( $self,$xbox )		= @_;
	if ( $xbox ne $empty_string ) {

		$sfimage->{_xbox}		= $xbox;
		$sfimage->{_note}		= $sfimage->{_note}.' xbox='.$sfimage->{_xbox};
		$sfimage->{_Step}		= $sfimage->{_Step}.' xbox='.$sfimage->{_xbox};

	} else { 
		print("sfimage, xbox, missing xbox,\n");
	 }
 }


=head2 sub ybox 


=cut

 sub ybox {

	my ( $self,$ybox )		= @_;
	if ( $ybox ne $empty_string ) {

		$sfimage->{_ybox}		= $ybox;
		$sfimage->{_note}		= $sfimage->{_note}.' ybox='.$sfimage->{_ybox};
		$sfimage->{_Step}		= $sfimage->{_Step}.' ybox='.$sfimage->{_ybox};

	} else { 
		print("sfimage, ybox, missing ybox,\n");
	 }
 }


=head2 sub get_max_index

max index = number of input variables -1
 
=cut
 
sub get_max_index {
 	  my ($self) = @_;
    my $max_index = 51;

    return($max_index);
}
 
 
1;