package App::SeismicUnixGui::configs::big_streams::Project_config;

=head1 DOCUMENTATION

=head2 SYNOPSIS 

	NAME:     Project_config 
	Author:   Juan M. Lorenzo 
	Date:     December 31, 2017 
	Purpose:  Helps create Project Directores  
 		      Helps establish system-wide and local directories

=head2 NEEDS

 System_Variables package
 manage_dirs_by package

=cut

=head2 CHANGES and their DATES

 V. 1.0.2 May 3, 2018  Project.config also exists in
 ~/home/user/.LSU/configuration/Project_name/Project/Project.config
 
 Feb 11, 2019 removed automatic creation of ~segy/raw directory

 TODO Load all the defined directories into the environment on the
 first use of this program  

 Nov 2026 Added madagascar option

B<Version 1.0.3, December 17, 2026>

Added support for Madagascar Regularly Sampled Format (RSF) data.
C<DATA_SEISMIC_RSF()> returns the project path for RSF files. When
Madagascar is selected in C<Project.config>, C<make_local_dirs()> creates
both the Madagascar working directory and the RSF data directory.

=head2 Declare variables in namespace

 
=cut

use Moose;
use File::Copy qw(copy);
use File::Spec;
use Carp qw(croak);
our $VERSION = '1.0.3';

use aliased 'App::SeismicUnixGui::misc::manage_dirs_by';
use App::SeismicUnixGui::misc::control '0.0.3';
use aliased 'App::SeismicUnixGui::misc::control';
use aliased 'App::SeismicUnixGui::misc::readfiles';
use aliased 'App::SeismicUnixGui::misc::L_SU_global_constants';
use aliased 'App::SeismicUnixGui::misc::dirs';

my $readfiles         = readfiles->new();
my $control           = control->new;
my $dirs              = dirs->new();
my $get               = L_SU_global_constants->new();
my $global_lib        = $get->global_libs();
my $GLOBAL_CONFIG_LIB = $global_lib->{_configs_big_streams};

my $manage_dirs_by = manage_dirs_by->new();

=head2 set local vaiables

=cut

my $var = $get->var();

my $Project = {
	_ref_DIR             => '',
	_ref_DIR_FUNCTION    => '',
	_HOME                => '',
	_date                => '',
	_geomaps_is_selected => '',
	_geopsy_is_selected  => '',
	_grass_is_selected   => '',
	_matlab_is_selected  => '',
	_immodpg_is_selected => '',
	_madagascar_is_selected=>'',
	_r_is_selected       => '',
	_sqlite_is_selected  => '',
	_line                => '',
	_component           => '',
	_stage               => '',
	_process             => '',
	_subUser             => '',
	_DATA_GEOMAPS                 => '',
	_DATA_GEOMAPS_BIN             => '',
	_DATA_GEOMAPS_GOOGLE          => '',	
	_DATA_GEOMAPS_TEXT            => '',
	_DATA_GEOMAPS_TOPO            => '',
	_GEOMAPS_IMAGES               => '',
	_GEOMAPS_IMAGES_JPEG          => '',
	_GEOMAPS_IMAGES_PNG           => '',
	_GEOMAPS_IMAGES_TIF           => '',
	_GEOMAPS_IMAGES_PS            => '',
	_PROJECT_HOME                 => '',
	_DATA_GAMMA_WELL              => '',
	_DATA_GAMMA_WELL_TXT          => '',
	_DATA_GEOTECH_WELL_TXT        => '',
	_DATA_GEOTECH_WELL_XL         => '',
	_DATA_RESISTIVITY_SURFACE     => '',
	_DATA_RESISTIVITY_SURFACE_TXT => '',
	_DATA_RESISTIVITY_WELL        => '',
	_DATA_RESISTIVITY_WELL_TXT    => '',
	_GMT_SEISMIC                  => '',
	_GMT_GEOMAPS                  => '',
	_GOOGLE_GEOMAPS               => '',	
	_GRASS_GEOMAPS                => '',
	_DATA_SEISMIC              => '',
	_DATA_SEISMIC_BIN          => '',
	_DATA_SEISMIC_DAT          => '',
	_DATA_SEISMIC_ININT        => '',
	_DATA_SEISMIC_MATLAB       => '',
	_DATA_SEISMIC_PASSCAL_SEGY => '',
	_DATA_SEISMIC_R            => '',
	_DATA_SEISMIC_RSEIS        => '',
	_DATA_SEISMIC_RSF          => '',
	_DATA_SEISMIC_SAC          => '',
	_DATA_SEISMIC_SEG2         => '',
	_DATA_SEISMIC_SEGB         => '',
	_DATA_SEISMIC_SEGD         => '',
	_DATA_SEISMIC_SEGY         => '',
	_DATA_SEISMIC_SEGY_RAW     => '',
	_DATA_SEISMIC_SIERRA_SEGY  => '',
	_DATA_SEISMIC_SU           => '',
	_DATA_SEISMIC_SU_RAW       => '',
	_DATA_SEISMIC_TXT          => '',
	_DATA_SEISMIC_VEL          => '',
	_DATA_SEISMIC_WELL         => '',
	_DATA_SEISMIC_XL           => '',
	_DATA_SEISMIC_WELL_SYNSEIS => '',
	_DATA_WELL                 => '',
	_DATABASE_SEISMIC_SQLITE   => '',
	_FAST_TOMO                 => '',
	_GEOPSY                    => '',
	_GEOPSY_EARTH_MODEL        => '',
	_GEOPSY_FORWARD_MODEL      => '',
	_GEOPSY_PARAMS             => '',
	_GEOPSY_PICKS              => '',
	_GEOPSY_PICKS_RAW          => '',
	_GEOPSY_PROFILES           => '',
	_GEOPSY_TARGETS            => '',
	_ISOLA                     => '',
	_C_SEISMIC                 => '',
	_CPP_SEISMIC               => '',
	_MADAGASCAR                => '',
	_MATLAB_GEOMAPS            => '',
	_MATLAB_WELL               => '',
	_MATLAB_SEISMIC            => '',
	_IMMODPG                   => '',
	_IMMODPG_INVISIBLE         => '',
	_MMODPG                    => '',
	_MOD2D_TOMO                => '',
	_PL_SEISMIC                => '',
	_PL_SEISMIC_SPECFEM2D      => '',
	_PL_GEOMAPS                => '',
	_PL_RESISTIVITY_SURFACE       => '',
	_PL_WELL                      => '',
	_PROJECT_HOME                 => '',
	_RESISTIVITY_SURFACE          => '',
	_R_GAMMA_WELL                 => '',
	_R_RESISTIVITY_SURFACE        => '',
	_R_RESISTIVITY_WELL_R_SEISMIC => '',
	_R_SEISMIC                    => '',
	_R_WELL                       => '',
	_SH_SEISMIC                   => '',
	_PS_SEISMIC                   => '',
	_PS_WELL                      => '',
	_RAYINVR                      => '',
	_SQLITE                       => '',
	_SURFACE                      => '',
	_TEMP_DATA_GEOMAPS            => '',
	_TEMP_DATA_SEISMIC            => '',
	_TEMP_DATA_SEISMIC_SU         => '',
	_TEMP_FAST_TOMO               => '',
	_WELL                         => '',
};

=head2 definitions

=cut

sub _get_home {
    return $ENV{HOME} if defined $ENV{HOME} && length $ENV{HOME};
    croak 'HOME environment variable is not set';
}

=head2 sub _get_ACTIVE_PROJECT{

upper case ACTIVE_PROJECT 
PATH to the defatul Project.config

=cut

sub _get_ACTIVE_PROJECT {
    return File::Spec->catdir(_get_home(), '.L_SU', 'configuration', 'active');
}

=head2 sub _basic_dirs

    	e.g., $GLOBAL_CONFIG_LIB:  as /usr/local/pl/L_SU/configs/big_streams
    	first 2 cases are deprecated 1.17.26
=cut

sub _basic_dirs {
    my $active_dir = _get_ACTIVE_PROJECT();
    my $config = File::Spec->catfile($active_dir, 'Project.config');

    unless (-f $config) {
        my $default = File::Spec->catfile($GLOBAL_CONFIG_LIB, 'Project.config');
        croak "Default configuration not found: $default" unless -f $default;
        $manage_dirs_by->make_dir($active_dir);
        copy($default, $config)
            or croak "Cannot copy $default to $config: $!";
    }

    my ($names, $values) = $readfiles->configs($config);
    croak "Invalid configuration: $config"
        unless ref($names) eq 'ARRAY' && ref($values) eq 'ARRAY';

    croak "Configuration names and values have different lengths: $config"
        unless @$names == @$values;

    $Project->{_ref_DIR_FUNCTION} = $names;
    $Project->{_ref_DIR} = $values;
    _change_basic_dirs();
    return ();
}

=head2 _set_dirs

=cut

sub _set_dirs {
	my ($self) = @_;

    _basic_dirs();
    _system_dirs();

	return ();
}

=head2 sub basic_dirs

    	e.g., $GLOBAL_CONFIG_LIB:  as /usr/local/pl/L_SU/configs/big_streams
=cut

sub basic_dirs {
    return _basic_dirs();
}

=head2  Up-to-date
	
	 configuration file

=cut 

sub _change_basic_dirs {
	my ($self) = @_;

	my @CFG;
	my ( $component,     $stage,        $process );
	my ( $date,          $line,         $subUser );
	my ( $HOME,          $PROJECT_HOME, $site, $spare_dir );
	my ( $geomaps_logic, $geopsy_logic, $matlab_logic );
	my ( $gmt_logic,     $grass_logic );
	my ( $immodpg_logic, $madagascar_logic, $r_logic, $sqlite_logic, );

	my $length = scalar @{ $Project->{_ref_DIR} };

	for ( my $i = 0, my $j = 0 ; $i < $length ; $i++, $j = $j + 2 ) {

		$CFG[$j] = @{ $Project->{_ref_DIR_FUNCTION} }[$i];
		$CFG[ ( $j + 1 ) ] = @{ $Project->{_ref_DIR} }[$i];

	}

	$HOME         = $CFG[1];
	$PROJECT_HOME = $CFG[3];
	$site         = $CFG[5];
#	print("L 472 Project_config,make_local_dirs,PROJECT_HOME=$PROJECT_HOME\n");

	$spare_dir = $control->empty_directory( \$CFG[7] );
	$date      = $CFG[9];
	$component = $CFG[11];
	$line      = $CFG[13];
	$subUser   = $CFG[15];

	# print("Project_config,CFG[($i)],CFG[($i+1)]: $CFG[$i], $CFG[($i+1)]\n");
	$geomaps_logic = $control->set_str2logic( $CFG[17] );
	$geopsy_logic  = $control->set_str2logic( $CFG[19] );
	$gmt_logic     = $control->set_str2logic( $CFG[21] );

	$grass_logic   = $control->set_str2logic( $CFG[23] );
	$madagascar_logic = $control->set_str2logic( $CFG[25] );
	$matlab_logic  = $control->set_str2logic( $CFG[27] );
	$immodpg_logic = $control->set_str2logic( $CFG[29] );
	$r_logic       = 0;
	$sqlite_logic  = $control->set_str2logic( $CFG[31] );

#print("L495 Project_config,_change_basic_dirs PROJECT_HOME=$Project->{_PROJECT_HOME}\n");
# print("1. Project_config,_change_basic_dirs spare_dir=----$spare_dir----\n");

=head2 Convert hydraulic fracturing format to seismic format
 
=cut

	my $site_bck      = $site;
	my $date_bck      = $date;
	my $line_bck      = $line;
	my $component_bck = $component;
	my $spare_dir_bck = $spare_dir;

	# print("Project_config, change_basic_dirs, spare_dir_bck: $spare_dir\n\n");
	$date      = $site_bck;
	$stage     = $component_bck;
	$component = $date_bck;
	$process   = $line_bck;
	$line      = $spare_dir_bck;


# 		# print ("Looking for old-style configuration file\n\n");
# 		# print("Using old-style configuration file\n\n");


	$Project->{_HOME}                = $HOME;
	$Project->{_date}                = $date;
	$Project->{_line}                = $line;
	$Project->{_component}           = $component;
	$Project->{_stage}               = $stage;
	$Project->{_process}             = $process;
	$Project->{_PROJECT_HOME}        = $PROJECT_HOME;
	$Project->{_subUser}             = $subUser;
	$Project->{_geomaps_is_selected} = $geomaps_logic;
	$Project->{_geopsy_is_selected}  = $geopsy_logic;

	$Project->{_grass_is_selected}   = $grass_logic;
	$Project->{_gmt_is_selected}     = $gmt_logic;
	$Project->{_madagascar_is_selected}  = $madagascar_logic;
	$Project->{_matlab_is_selected}  = $matlab_logic;
	$Project->{_immodpg_is_selected} = $immodpg_logic;
	$Project->{_r_is_selected}       = $r_logic;
	$Project->{_sqlite_is_selected}  = $sqlite_logic;

	return ();
}

=head2 DIRECTORY DEFINITIONS

 Be careful in changing the following order.
 Clean ticks if needed.

=cut

sub _system_dirs {

	my $HOME         = $Project->{_HOME};
	my $date         = $Project->{_date};
	my $line         = $Project->{_line};
	my $component    = $Project->{_component};
	my $stage        = $Project->{_stage};
	my $process      = $Project->{_process};
	my $PROJECT_HOME = $Project->{_PROJECT_HOME};
	my $subUser      = $Project->{_subUser};

  # print(" Project_config, _system_dirs, Before PROJECT_HOME $PROJECT_HOME\n");
	$PROJECT_HOME =~ s/\'//g;

#  print(" L 587 Project_config, _system_dirs, After PROJECT_HOME $PROJECT_HOME\n");
  #print(" Project_config, _system_dirs, Before subUser: $subUser \n");

	if ( length $subUser ) {
		$subUser =~ s/\'//g;
		# print(" Project_config, _system_dirs, After subUser: $subUser \n");
	}
	else {
		# print("New L_SU project detected: Project_config, _system_dirs\n");
	}

	my $DATE_LINE_COMPONENT_STAGE_PROCESS =
	  $date . '/' . $line . '/' . $component . '/' . $stage . '/' . $process;
	$DATE_LINE_COMPONENT_STAGE_PROCESS =~ s/\'//g;

	# print("Project_config, _system_dirs,DATE_LINE_COMPONENT_STAGE_PROCESS=$DATE_LINE_COMPONENT_STAGE_PROCESS\n");

	my $GEOMAPS = $PROJECT_HOME . '/geomaps';

	my $WELL                = $PROJECT_HOME . '/well';
	my $SEISMIC             = $PROJECT_HOME . '/seismics';
	my $GAMMA_WELL          = $WELL . '/gamma';
	my $GEOTECH_WELL        = $WELL . '/geotech';
	my $RESISTIVITY_SURFACE = $PROJECT_HOME . '/' . 'resistivity_surface';
	my $RESISTIVITY_WELL    = $WELL . '/resistivity';
	my $SEISMIC_WELL        = $WELL . '/seismics';

	my $DATA_SEISMIC             = $SEISMIC . '/data';
	my $DATA_RESISTIVITY_SURFACE = $RESISTIVITY_SURFACE . '/data';    # legacy
	my $DATA_GEOMAPS             = $GEOMAPS . '/data';


	my $DATA_GAMMA_WELL       = $GAMMA_WELL . '/data';
	my $DATA_GEOTECH_WELL     = $GEOTECH_WELL . '/data';
	my $DATA_RESISTIVITY_WELL = $RESISTIVITY_WELL . '/data';
	my $DATA_SEISMIC_WELL     = $SEISMIC_WELL . '/data';

	my $SEISMIC_SQLITE = $SEISMIC . '/sqlite';
	my $SQLITE_SEISMIC = $SEISMIC . '/sqlite';

	my $DATABASE_SEISMIC_SQLITE =
		$SEISMIC_SQLITE . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $DATABASE_SQLITE_SEISMIC =
		$SQLITE_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $FAST_TOMO =
		$SEISMIC
	  . '/fast_tomo/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GEOPSY =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GEOPSY_EARTH_MODEL =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser. '/'
	  . 'dispersion_model' .'/'
	  . 'earth_model' ; 

	my $GEOPSY_FORWARD_MODEL =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser. '/'
	  . 'dispersion_model' .'/'
	  . 'modes' ;

	my $GEOPSY_MAKEUP =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'makeup';

	my $GEOPSY_PARAMS =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'params';

	my $GEOPSY_PICKS =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/' . 'picks';

	my $GEOPSY_PICKS_RAW = $GEOPSY_PICKS . '/' . 'raw';

	my $GEOPSY_PROFILES =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'profiles';

	my $GEOPSY_TARGETS =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'targets';

	my $IMAGES_SEISMIC  = $SEISMIC . '/images';
	my $IMAGES_WELL     = $WELL . '/images';
	my $GEOMAPS_IMAGES  = $GEOMAPS . '/images';

	my $GIF_SEISMIC =
		$IMAGES_SEISMIC . '/' . 'gif' . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;


	my $PS_SEISMIC =
		$IMAGES_SEISMIC . '/' . 'ps' . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $PS_WELL =
		$IMAGES_WELL . '/' . 'ps' . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $ISOLA =
		$SEISMIC
	  . '/isola/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GMT_SEISMIC =
	  $SEISMIC . '/gmt/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $GMT_GEOMAPS =
	  $GEOMAPS . '/gmt/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $GOOGLE_GEOMAPS =
		$GEOMAPS
	  . '/google/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GRASS_GEOMAPS =
		$GEOMAPS
	  . '/grass/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $C_SEISMIC =
	  $SEISMIC . '/c/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $CPP_SEISMIC =
	  $SEISMIC . '/cpp/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $MADAGASCAR =
		$SEISMIC
	  . '/madagascar/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $MATLAB_SEISMIC =
		$SEISMIC
	  . '/matlab/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $MATLAB_WELL =
	  $WELL . '/matlab/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $MATLAB_GEOMAPS =
		$GEOMAPS
	  . '/matlab/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $MMODPG =
		$SEISMIC
	  . '/mmodpg/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $IMMODPG =
		$SEISMIC
	  . '/mmodpg/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $IMMODPG_INVISIBLE =
	  ("$SEISMIC/mmodpg/$DATE_LINE_COMPONENT_STAGE_PROCESS/$subUser/.immodpg");

	my $MOD2D_TOMO = $SEISMIC . '/fast_tomo/All/mod2d';


	my $PL_RESISTIVITY_SURFACE =
		$RESISTIVITY_SURFACE . '/pl/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $PL_SEISMIC =
	  $SEISMIC . '/pl/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $PL_SEISMIC_SPECFEM2D = 
      $PL_SEISMIC . '/specfem2d';
	my $PY_SEISMIC =
	  $SEISMIC . '/SUG_py/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $PL_GEOMAPS =	
	  $GEOMAPS . '/pl/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $PL_WELL =
	  $WELL . '/pl/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $R_RESISTIVITY_WELL =
		$RESISTIVITY_WELL . '/r/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $R_RESISTIVITY_SURFACE =
		$RESISTIVITY_SURFACE . '/r/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $R_GAMMA_WELL =
	  $GAMMA_WELL . '/r/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $R_SEISMIC =
	  $SEISMIC . '/r/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $R_WELL =
	  $WELL . '/r/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $RAYINVR =
		$SEISMIC
	  . '/rayinvr/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;


	my $SH_SEISMIC =
	  $SEISMIC . '/sh/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $DATA_RESISTIVITY_WELL_TXT =
		$DATA_RESISTIVITY_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_RESISTIVITY_SURFACE_TXT =
		$DATA_RESISTIVITY_SURFACE . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_GAMMA_WELL_TXT =
		$DATA_GAMMA_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_GEOTECH_WELL_TXT =
		$DATA_GEOTECH_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_GEOTECH_WELL_XL =
		$DATA_GEOTECH_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/xl' . '/'
	  . $subUser;

	my $DATA_SEISMIC_BIN =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/bin' . '/'
	  . $subUser;

	my $DATA_SEISMIC_DAT =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/dat' . '/'
	  . $subUser;

	my $DATA_SEISMIC_ININT =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/inint' . '/'
	  . $subUser;

	my $DATA_SEISMIC_MATLAB =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/matlab' . '/'
	  . $subUser;

	my $DATA_SEISMIC_PASSCAL_SEGY =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/passcal_segy' . '/'
	  . $subUser;

	my $DATA_SEISMIC_R =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/r' . '/'
	  . $subUser;

	my $DATA_SEISMIC_RSEIS =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/rseis' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SAC =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/sac' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEG2 =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/seg2' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEGB =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/segb' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEGD =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/segd' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SIERRA_SEGY =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/sierra_segy' . '/'
	  . $subUser;

	my $DATA_SEISMIC_RSF =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/rsf' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SU =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/su' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SU_RAW = $DATA_SEISMIC_SU . '/' . 'raw';

	my $DATA_SEISMIC_SEGY =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . 'segy' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEGY_RAW = $DATA_SEISMIC_SEGY . '/' . 'raw';

	my $DATA_SEISMIC_VEL =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/vel' . '/'
	  . $subUser;

	my $DATA_SEISMIC_WELL_SYNSEIS =
		$DATA_SEISMIC_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/synseis' . '/'
	  . $subUser;

	my $DATA_SEISMIC_TXT =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;
	  
	my $DATA_SEISMIC_XL =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/xl' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_GOOGLE =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/google' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_TEXT =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/text' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_TOPO =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/topo' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_BIN =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/bin' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_JPEG =
		$GEOMAPS_IMAGES . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/jpeg' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_PNG =
		$GEOMAPS_IMAGES  . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/png' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_TIF =
		$GEOMAPS_IMAGES  . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/tif' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_PS =
		$GEOMAPS_IMAGES . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/ps' . '/'
	  . $subUser;

	my $TEMP_DATA_GEOMAPS =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/temp' . '/'
	  . $subUser;

	my $TEMP_DATA_SEISMIC =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/temp' . '/'
	  . $subUser;

	my $TEMP_DATA_SEISMIC_SU = $DATA_SEISMIC_SU . '/.temp' . '/' . $subUser;

	my $TEMP_FAST_TOMO = $FAST_TOMO . '/temp' . '/' . $subUser;

	$Project->{_DATA_GEOMAPS}        = $DATA_GEOMAPS;
	$Project->{_DATA_GEOMAPS_BIN}    = $DATA_GEOMAPS_BIN;
	$Project->{_DATA_GEOMAPS_TOPO}   = $DATA_GEOMAPS_TOPO;
	$Project->{_GEOMAPS_IMAGES}      = $GEOMAPS_IMAGES;
	$Project->{_GEOMAPS_IMAGES_JPEG} = $GEOMAPS_IMAGES_JPEG;
	$Project->{_GEOMAPS_IMAGES_PNG}  = $GEOMAPS_IMAGES_PNG;
	$Project->{_GEOMAPS_IMAGES_TIF}  = $GEOMAPS_IMAGES_TIF;
	$Project->{_GEOMAPS_IMAGES_PS}   = $GEOMAPS_IMAGES_PS;
	$Project->{_DATA_GEOMAPS_GOOGLE} = $DATA_GEOMAPS_GOOGLE;
	$Project->{_DATA_GEOMAPS_TEXT}   = $DATA_GEOMAPS_TEXT;
	
	#print("3. Project_config,DATA_GEOMAPS_TEXT=$DATA_GEOMAPS_TEXT\n");

	$Project->{_PROJECT_HOME}        = $PROJECT_HOME;
	$Project->{_DATA_GAMMA_WELL}     = $DATA_GAMMA_WELL;
	$Project->{_DATA_GAMMA_WELL_TXT} = $DATA_GAMMA_WELL_TXT;

	$Project->{_DATA_GEOTECH_WELL}     = $DATA_GEOTECH_WELL;
	$Project->{_DATA_GEOTECH_WELL_TXT} = $DATA_GEOTECH_WELL_TXT;
	$Project->{_DATA_GEOTECH_WELL_XL}  = $DATA_GEOTECH_WELL_XL;
	
	$Project->{_DATA_RESISTIVITY_SURFACE}     = $DATA_RESISTIVITY_SURFACE;
	$Project->{_DATA_RESISTIVITY_SURFACE_TXT} = $DATA_RESISTIVITY_SURFACE_TXT;
	$Project->{_DATA_RESISTIVITY_WELL}        = $DATA_RESISTIVITY_WELL;
	$Project->{_DATA_RESISTIVITY_WELL_TXT}    = $DATA_RESISTIVITY_WELL_TXT;

	$Project->{_DATA_SEISMIC_BIN}          = $DATA_SEISMIC_BIN;
	$Project->{_DATA_SEISMIC_DAT}          = $DATA_SEISMIC_DAT;
	$Project->{_DATA_SEISMIC_ININT}        = $DATA_SEISMIC_ININT;
	$Project->{_DATA_SEISMIC_MATLAB}       = $DATA_SEISMIC_MATLAB;
	$Project->{_DATA_SEISMIC}              = $DATA_SEISMIC;
	$Project->{_DATA_SEISMIC_PASSCAL_SEGY} = $DATA_SEISMIC_PASSCAL_SEGY;
	$Project->{_DATA_SEISMIC_R}            = $DATA_SEISMIC_R;
	$Project->{_DATA_SEISMIC_RSEIS}        = $DATA_SEISMIC_RSEIS;
	$Project->{_DATA_SEISMIC_RSF}          = $DATA_SEISMIC_RSF;
	$Project->{_DATA_SEISMIC_SAC}          = $DATA_SEISMIC_SAC;
	$Project->{_DATA_SEISMIC_SEG2}         = $DATA_SEISMIC_SEG2;
	$Project->{_DATA_SEISMIC_SEGB}         = $DATA_SEISMIC_SEGB;
	$Project->{_DATA_SEISMIC_SEGD}         = $DATA_SEISMIC_SEGD;
	$Project->{_DATA_SEISMIC_SEGY}         = $DATA_SEISMIC_SEGY;
	$Project->{_DATA_SEISMIC_SEGY_RAW}     = $DATA_SEISMIC_SEGY_RAW;
	$Project->{_DATA_SEISMIC_SIERRA_SEGY}  = $DATA_SEISMIC_SIERRA_SEGY;
	$Project->{_DATA_SEISMIC_SU}           = $DATA_SEISMIC_SU;
	$Project->{_DATA_SEISMIC_SU_RAW}       = $DATA_SEISMIC_SU_RAW;
	$Project->{_DATA_SEISMIC_TXT}          = $DATA_SEISMIC_TXT;
	$Project->{_DATA_SEISMIC_VEL}          = $DATA_SEISMIC_VEL;
	$Project->{_DATA_SEISMIC_WELL}         = $DATA_SEISMIC_WELL;
	$Project->{_DATA_SEISMIC_WELL_SYNSEIS} = $DATA_SEISMIC_WELL_SYNSEIS;
	$Project->{_DATA_SEISMIC_XL}           = $DATA_SEISMIC_XL;
	$Project->{_DATABASE_SEISMIC_SQLITE}   = $DATABASE_SEISMIC_SQLITE;
	$Project->{_FAST_TOMO}                 = $FAST_TOMO;
	
	$Project->{_GEOPSY}                    = $GEOPSY;
	$Project->{_GEOPSY_FORWARD_MODEL}      = $GEOPSY_FORWARD_MODEL;
	$Project->{_GEOPSY_EARTH_MODEL}        = $GEOPSY_EARTH_MODEL;
	$Project->{_GEOPSY_MAKEUP}             = $GEOPSY_MAKEUP;
	$Project->{_GEOPSY_PARAMS}             = $GEOPSY_PARAMS;
	$Project->{_GEOPSY_PICKS}              = $GEOPSY_PICKS;
	$Project->{_GEOPSY_PICKS_RAW}          = $GEOPSY_PICKS_RAW;
	$Project->{_GEOPSY_PROFILES}           = $GEOPSY_PROFILES;
	$Project->{_GEOPSY_TARGETS}            = $GEOPSY_TARGETS;

	$Project->{_GMT_SEISMIC}               = $GMT_SEISMIC;
	$Project->{_GMT_GEOMAPS}               = $GMT_GEOMAPS;
	$Project->{_GOOGLE_GEOMAPS}            = $GOOGLE_GEOMAPS;	
	$Project->{_GRASS_GEOMAPS}             = $GRASS_GEOMAPS;
	$Project->{_IMMODPG}           = $IMMODPG;
	$Project->{_IMMODPG_INVISIBLE} = $IMMODPG_INVISIBLE;
	$Project->{_ISOLA}             = $ISOLA;
	$Project->{_C_SEISMIC}         = $C_SEISMIC;
	$Project->{_CPP_SEISMIC}       = $CPP_SEISMIC;
	$Project->{_MADAGASCAR}        = $MADAGASCAR;	
	$Project->{_MATLAB_GEOMAPS}    = $MATLAB_GEOMAPS;
	$Project->{_MATLAB_WELL}       = $MATLAB_WELL;
	$Project->{_MATLAB_SEISMIC}    = $MATLAB_SEISMIC;
	$Project->{_MMODPG}            = $MMODPG;
	$Project->{_MOD2D_TOMO}        = $MOD2D_TOMO;


	# print("Project_config,_system_dirs,PL_SEISMIC = $PL_SEISMIC\n");
	$Project->{_PL_GEOMAPS} = $PL_GEOMAPS;
	$Project->{_PL_WELL}    = $PL_WELL;


	$Project->{_PL_RESISTIVITY_SURFACE} = $PL_RESISTIVITY_SURFACE;
	$Project->{_PL_SEISMIC}             = $PL_SEISMIC;
	$Project->{_PL_SEISMIC_SPECFEM2D}   = $PL_SEISMIC_SPECFEM2D;
	$Project->{_PY_SEISMIC}             = $PY_SEISMIC;
	$Project->{_RESISTIVITY_SURFACE}    = $RESISTIVITY_SURFACE;
	$Project->{_R_GAMMA_WELL}           = $R_GAMMA_WELL;
	$Project->{_R_RESISTIVITY_SURFACE}  = $R_RESISTIVITY_SURFACE;
	$Project->{_R_RESISTIVITY_WELL}     = $R_RESISTIVITY_WELL;
	$Project->{_R_SEISMIC}              = $R_SEISMIC;
	$Project->{_R_WELL}                 = $R_WELL;
	$Project->{_SH_SEISMIC}             = $SH_SEISMIC;
	$Project->{_PS_SEISMIC}             = $PS_SEISMIC;
	$Project->{_PS_WELL}                = $PS_WELL;
	$Project->{_RAYINVR}                = $RAYINVR;
	$Project->{_TEMP_DATA_GEOMAPS}      = $TEMP_DATA_GEOMAPS;
	$Project->{_TEMP_DATA_SEISMIC}      = $TEMP_DATA_SEISMIC;
	$Project->{_TEMP_DATA_SEISMIC_SU}   = $TEMP_DATA_SEISMIC_SU;
	$Project->{_TEMP_FAST_TOMO}         = $TEMP_FAST_TOMO;
	$Project->{_WELL}                   = $WELL;


	return ();
}

=head2 DIRECTORY DEFINITIONS

 Be careful in changing the following order

=cut

sub system_dirs {

	my ($self) = @_;

	my $HOME         = $Project->{_HOME};
	my $date         = $Project->{_date};
	my $line         = $Project->{_line};
	my $component    = $Project->{_component};
	my $stage        = $Project->{_stage};
	my $process      = $Project->{_process};
	my $PROJECT_HOME = $Project->{_PROJECT_HOME};
	my $subUser      = $Project->{_subUser};

#    print("L1236 $PROJECT_HOME\n");
	my $DATE_LINE_COMPONENT_STAGE_PROCESS =
	  $date . '/' . $line . '/' . $component . '/' . $stage . '/' . $process;

	my $GEOMAPS      = $PROJECT_HOME . '/geomaps';
	my $DATA_GEOMAPS = $GEOMAPS . '/data';

	my $SURFACE = $PROJECT_HOME . '/surface';    # legacy

	my $RESISTIVITY = $PROJECT_HOME . '/resistivity';

	# print("Project_config,RESISTIVITY=$RESISTIVITY\n");
	my $RESISTIVITY_SURFACE = $RESISTIVITY . '_surface';

	# print("Project_config,RESISTIVITY_SURFACE=$RESISTIVITY_SURFACE\n");
	my $DATA_RESISTIVITY         = $RESISTIVITY . '/data';
	my $DATA_RESISTIVITY_SURFACE = $RESISTIVITY_SURFACE . '/data';

	my $SEISMIC      = $PROJECT_HOME . '/seismics';
	my $DATA_SEISMIC = $SEISMIC . '/data';

	my $WELL             = $PROJECT_HOME . '/well';
	my $GAMMA_WELL       = $WELL . '/gamma';
	my $GEOTECH_WELL     = $WELL . '/geotech';
	my $SEISMIC_WELL     = $WELL . '/seismics';
	my $RESISTIVITY_WELL = $WELL . '/resistivity';

	my $DATA_GAMMA_WELL       = $GAMMA_WELL . '/data';
	my $DATA_GEOTECH_WELL     = $GEOTECH_WELL . '/data';
	my $DATA_RESISTIVITY_WELL = $RESISTIVITY_WELL . '/data';
	my $DATA_SEISMIC_WELL     = $SEISMIC_WELL . '/data';


	my $SEISMIC_SQLITE = $SEISMIC . '/sqlite';
	my $SQLITE_SEISMIC = $SEISMIC . '/sqlite';


	my $DATABASE_SEISMIC_SQLITE =
		$SEISMIC_SQLITE . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $DATABASE_SQLITE_SEISMIC =
		$SQLITE_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $FAST_TOMO =
		$SEISMIC
	  . '/fast_tomo/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GEOPSY =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GEOPSY_EARTH_MODEL =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'dispersion_model' .'/'
	  . 'earth_model';

	my $GEOPSY_FORWARD_MODEL =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'dispersion_model' . '/'
	  . 'mode';	

	my $GEOPSY_MAKEUP =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'makeup';	

	my $GEOPSY_PARAMS =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'params';

	my $GEOPSY_PICKS =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/' . 'picks';

	my $GEOPSY_PICKS_RAW = $GEOPSY_PICKS . '/' . 'raw';

	my $GEOPSY_PROFILES =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'profiles';

	my $GEOPSY_TARGETS =
		$SEISMIC
	  . '/geopsy/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser . '/'
	  . 'targets';

	my $IMAGES_SEISMIC = $SEISMIC . '/images';
	my $IMAGES_WELL    = $WELL . '/images';
	my $GEOMAPS_IMAGES  = $GEOMAPS . '/images';


	my $LIBRE_IMPRESS_SEISMIC =
		$IMAGES_SEISMIC
	  . '/libre_impress/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;


	my $PS_SEISMIC =
		$IMAGES_SEISMIC . '/' . 'ps' . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $PS_WELL =
		$IMAGES_WELL . '/' . 'ps' . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $ISOLA =
		$SEISMIC
	  . '/isola/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GMT_SEISMIC =
	  $SEISMIC . '/gmt/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $GMT_GEOMAPS =
	  $GEOMAPS . '/gmt/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $GOOGLE_GEOMAPS =
		$GEOMAPS
	  . '/google/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $GRASS_GEOMAPS =
		$GEOMAPS
	  . '/grass/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser; 

	my $C_SEISMIC =
	  $SEISMIC . '/c/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $CPP_SEISMIC =
	  $SEISMIC . '/cpp/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $MADAGASCAR =
	   $SEISMIC
	  . '/madagascar/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $MATLAB_SEISMIC =
		$SEISMIC
	  . '/matlab/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $MATLAB_WELL =
	  $WELL . '/matlab/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $MATLAB_GEOMAPS =
		$GEOMAPS
	  . '/matlab/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $MMODPG =
		$SEISMIC
	  . '/mmodpg/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $IMMODPG =
		$SEISMIC
	  . '/mmodpg/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $IMMODPG_INVISIBLE =
		$SEISMIC
	  . '/mmodpg/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser
	  . '/.immodpg';

 # print("Project_config,system_dirs, IMMODPG_INVISIBLE: $IMMODPG_INVISIBLE\n");

	my $MOD2D_TOMO = $SEISMIC . '/fast_tomo/All/mod2d';

	my $PL_RESISTIVITY_SURFACE =
		$RESISTIVITY_SURFACE . '/pl/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $PL_SEISMIC =
	  $SEISMIC . '/pl/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $PY_SEISMIC =
	  $SEISMIC . '/SUG_py/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	#	 print("Project_config,system_dirs, PL_SEISMIC =
	my $PL_GEOMAPS =
	  $GEOMAPS . '/pl/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $PL_WELL =
	  $WELL . '/pl/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	
	my $PL_SEISMIC_SPECFEM2D = $PL_SEISMIC . '/specfem2d';

	my $R_RESISTIVITY_WELL =
		$RESISTIVITY_WELL . '/r/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $R_RESISTIVITY_SURFACE =
		$RESISTIVITY_SURFACE . '/r/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;
	my $R_GAMMA_WELL =
	  $GAMMA_WELL . '/r/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $R_SEISMIC =
	  $SEISMIC . '/r/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;
	my $R_WELL =
	  $WELL . '/r/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;


	my $RAYINVR =
		$SEISMIC
	  . '/rayinvr/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/'
	  . $subUser;

	my $SH_SEISMIC =
	  $SEISMIC . '/sh/' . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/' . $subUser;

	my $DATA_RESISTIVITY_WELL_TXT =
		$DATA_RESISTIVITY_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_RESISTIVITY_SURFACE_TXT =
		$DATA_RESISTIVITY_SURFACE . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_GAMMA_WELL_TXT =
		$DATA_GAMMA_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;

	my $DATA_GEOTECH_WELL_TXT =
		$DATA_GEOTECH_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;
	  
	my $DATA_GEOTECH_WELL_XL =
		$DATA_GEOTECH_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/xl' . '/'
	  . $subUser;  
	  
	my $DATA_SEISMIC_BIN =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/bin' . '/'
	  . $subUser;

	my $DATA_SEISMIC_DAT =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/dat' . '/'
	  . $subUser;

	my $DATA_SEISMIC_ININT =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/inint' . '/'
	  . $subUser;

	my $DATA_SEISMIC_MATLAB =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/matlab' . '/'
	  . $subUser;

	my $DATA_SEISMIC_PASSCAL_SEGY =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/passcal_segy' . '/'
	  . $subUser;

	my $DATA_SEISMIC_R =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/r' . '/'
	  . $subUser;

	my $DATA_SEISMIC_RSEIS =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/rseis' . '/'
	  . $subUser;

	my $DATA_SEISMIC_RSF =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/rsf' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SAC =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/sac' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEG2 =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/seg2' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEGB =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/segb' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEGD =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/segd' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SIERRA_SEGY =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/sierra_segy' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SU =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/su' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SU_RAW = $DATA_SEISMIC_SU . '/' . 'raw';

	my $DATA_SEISMIC_SEGY =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/segy' . '/'
	  . $subUser;

	my $DATA_SEISMIC_SEGY_RAW = $DATA_SEISMIC_SEGY . '/' . 'raw';

	my $DATA_SEISMIC_VEL =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/vel' . '/'
	  . $subUser;

	my $DATA_SEISMIC_TXT =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/txt' . '/'
	  . $subUser;
	  
	my $DATA_SEISMIC_XL =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/xl' . '/'
	  . $subUser;

	my $DATA_SEISMIC_WELL_SYNSEIS =
		$DATA_SEISMIC_WELL . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/synseis' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_GOOGLE =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/google' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_TEXT =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/text' . '/'
	  . $subUser;

	# print("2. Project_config,DATA_GEOMAPS_TEXT=$DATA_GEOMAPS_TEXT\n");

	my $DATA_GEOMAPS_TOPO =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/topo' . '/'
	  . $subUser;

	my $DATA_GEOMAPS_BIN =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/bin' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_JPEG =
		$GEOMAPS_IMAGES . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/jpeg' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_PNG =
		$GEOMAPS_IMAGES . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/png' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_TIF =
		$GEOMAPS_IMAGES . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/tif' . '/'
	  . $subUser;

	my $GEOMAPS_IMAGES_PS =
		$GEOMAPS_IMAGES . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS
	  . '/ps' . '/'
	  . $subUser;

	my $TEMP_DATA_GEOMAPS =
		$DATA_GEOMAPS . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/temp' . '/'
	  . $subUser;

	my $TEMP_DATA_SEISMIC =
		$DATA_SEISMIC . '/'
	  . $DATE_LINE_COMPONENT_STAGE_PROCESS . '/temp' . '/'
	  . $subUser;

	my $TEMP_DATA_SEISMIC_SU = $DATA_SEISMIC_SU . '/.temp' . '/' . $subUser;

	my $TEMP_FAST_TOMO = $FAST_TOMO . '/temp' . '/' . $subUser;

	$Project->{_DATA_GEOMAPS_GOOGLE} = $DATA_GEOMAPS_GOOGLE;
	$Project->{_DATA_GEOMAPS_TEXT}   = $DATA_GEOMAPS_TEXT;

	$Project->{_PROJECT_HOME}        = $PROJECT_HOME;
	$Project->{_DATA_GAMMA_WELL}     = $DATA_GAMMA_WELL;
	$Project->{_DATA_GAMMA_WELL_TXT} = $DATA_GAMMA_WELL_TXT;

	$Project->{_DATA_GEOTECH_WELL}     = $DATA_GEOTECH_WELL;
	$Project->{_DATA_GEOTECH_WELL_TXT} = $DATA_GEOTECH_WELL_TXT;
	$Project->{_DATA_GEOTECH_WELL_XL}  = $DATA_GEOTECH_WELL_XL;
	
	$Project->{_DATA_GEOMAPS}      = $DATA_GEOMAPS;
	$Project->{_DATA_GEOMAPS_BIN}  = $DATA_GEOMAPS_BIN;
	$Project->{_DATA_GEOMAPS_TOPO} = $DATA_GEOMAPS_TOPO;

	$Project->{_GEOMAPS_IMAGES}      = $GEOMAPS_IMAGES;
	$Project->{_GEOMAPS_IMAGES_JPEG} = $GEOMAPS_IMAGES_JPEG;
	$Project->{_GEOMAPS_IMAGES_PNG}  = $GEOMAPS_IMAGES_PNG;
	$Project->{_GEOMAPS_IMAGES_TIF}  = $GEOMAPS_IMAGES_TIF;
	$Project->{_GEOMAPS_IMAGES_PS}   = $GEOMAPS_IMAGES_PS;

	$Project->{_DATA_RESISTIVITY_SURFACE}     = $DATA_RESISTIVITY_SURFACE;
	$Project->{_DATA_RESISTIVITY_SURFACE_TXT} = $DATA_RESISTIVITY_SURFACE_TXT;
	$Project->{_DATA_RESISTIVITY_WELL}        = $DATA_RESISTIVITY_WELL;
	$Project->{_DATA_RESISTIVITY_WELL_TXT}    = $DATA_RESISTIVITY_WELL_TXT;

	$Project->{_DATA_SEISMIC_BIN}          = $DATA_SEISMIC_BIN;
	$Project->{_DATA_SEISMIC_DAT}          = $DATA_SEISMIC_DAT;
	$Project->{_DATA_SEISMIC_ININT}        = $DATA_SEISMIC_ININT;
	$Project->{_DATA_SEISMIC_MATLAB}       = $DATA_SEISMIC_MATLAB;
	$Project->{_GMT_SEISMIC}               = $GMT_SEISMIC;
	$Project->{_GMT_GEOMAPS}               = $GMT_GEOMAPS;
	$Project->{_GOOGLE_GEOMAPS}            = $GOOGLE_GEOMAPS;
	$Project->{_GRASS_GEOMAPS}             = $GRASS_GEOMAPS;
	$Project->{_DATA_SEISMIC}              = $DATA_SEISMIC;
	$Project->{_DATA_SEISMIC_PASSCAL_SEGY} = $DATA_SEISMIC_PASSCAL_SEGY;
	$Project->{_DATA_SEISMIC_R}            = $DATA_SEISMIC_R;
	$Project->{_DATA_SEISMIC_RSEIS}        = $DATA_SEISMIC_RSEIS;
	$Project->{_DATA_SEISMIC_RSF}          = $DATA_SEISMIC_RSF;
	$Project->{_DATA_SEISMIC_SAC}          = $DATA_SEISMIC_SAC;
	$Project->{_DATA_SEISMIC_SEG2}         = $DATA_SEISMIC_SEG2;
	$Project->{_DATA_SEISMIC_SEGB}         = $DATA_SEISMIC_SEGB;
	$Project->{_DATA_SEISMIC_SEGD}         = $DATA_SEISMIC_SEGD;
	$Project->{_DATA_SEISMIC_SEGY}         = $DATA_SEISMIC_SEGY;
	$Project->{_DATA_SEISMIC_SEGY_RAW}     = $DATA_SEISMIC_SEGY_RAW;
	$Project->{_DATA_SEISMIC_SIERRA_SEGY}  = $DATA_SEISMIC_SIERRA_SEGY;
	$Project->{_DATA_SEISMIC_SU}           = $DATA_SEISMIC_SU;
	$Project->{_DATA_SEISMIC_SU_RAW}       = $DATA_SEISMIC_SU_RAW;
	$Project->{_DATA_SEISMIC_TXT}          = $DATA_SEISMIC_TXT;
	$Project->{_DATA_SEISMIC_VEL}          = $DATA_SEISMIC_VEL;
	$Project->{_DATA_SEISMIC_WELL}         = $DATA_SEISMIC_WELL;
	$Project->{_DATA_SEISMIC_WELL_SYNSEIS} = $DATA_SEISMIC_WELL_SYNSEIS;
	$Project->{_DATA_SEISMIC_XL}           = $DATA_SEISMIC_XL;
	$Project->{_DATABASE_SEISMIC_SQLITE}   = $DATABASE_SEISMIC_SQLITE;
	$Project->{_FAST_TOMO}                 = $FAST_TOMO;
	$Project->{_GEOPSY}                    = $GEOPSY;
	$Project->{_GEOPSY_EARTH_MODEL}        = $GEOPSY_EARTH_MODEL;
	$Project->{_GEOPSY_FORWARD_MODEL}      = $GEOPSY_FORWARD_MODEL;
	$Project->{_GEOPSY_MAKEUP}             = $GEOPSY_MAKEUP;
	$Project->{_GEOPSY_PARAMS}             = $GEOPSY_PARAMS;
	$Project->{_GEOPSY_PICKS}              = $GEOPSY_PICKS;
	$Project->{_GEOPSY_PICKS_RAW}          = $GEOPSY_PICKS_RAW;
	$Project->{_GEOPSY_PROFILES}           = $GEOPSY_PROFILES;
	$Project->{_GEOPSY_TARGETS}            = $GEOPSY_TARGETS;

	$Project->{_ISOLA} = $ISOLA;

	$Project->{_LIBRE_IMPRESS_SEISMIC} = $LIBRE_IMPRESS_SEISMIC;
	$Project->{_C_SEISMIC}             = $C_SEISMIC;
	$Project->{_CPP_SEISMIC}           = $CPP_SEISMIC;
	$Project->{_MADAGASCAR}            = $MADAGASCAR;	
	$Project->{_MATLAB_GEOMAPS}        = $MATLAB_GEOMAPS;
	$Project->{_MATLAB_WELL}           = $MATLAB_WELL;
	$Project->{_MATLAB_SEISMIC}        = $MATLAB_SEISMIC;
	$Project->{_IMMODPG}               = $IMMODPG;
	$Project->{_IMMODPG_INVISIBLE}     = $IMMODPG_INVISIBLE;
	$Project->{_MOD2D_TOMO}            = $MOD2D_TOMO;

	$Project->{_PL_RESISTIVITY_SURFACE} = $PL_RESISTIVITY_SURFACE;
	$Project->{_PL_SEISMIC}             = $PL_SEISMIC;
	$Project->{_PL_SEISMIC_SPECFEM2D}   = $PL_SEISMIC_SPECFEM2D;
	$Project->{_PY_SEISMIC}             = $PY_SEISMIC;
	$Project->{_PL_GEOMAPS}             = $PL_GEOMAPS;
	$Project->{_PL_WELL}                = $PL_WELL;


	$Project->{_PS_SEISMIC}            = $PS_SEISMIC;
	$Project->{_PS_WELL}               = $PS_WELL;
	$Project->{_RESISTIVITY_SURFACE}   = $RESISTIVITY_SURFACE;
	$Project->{_R_GAMMA_WELL}          = $R_GAMMA_WELL;
	$Project->{_R_RESISTIVITY_SURFACE} = $R_RESISTIVITY_SURFACE;
	$Project->{_R_RESISTIVITY_WELL}    = $R_RESISTIVITY_WELL;
	$Project->{_R_SEISMIC}             = $R_SEISMIC;
	$Project->{_R_WELL}                = $R_WELL;
	$Project->{_SH_SEISMIC}            = $SH_SEISMIC;
	$Project->{_RAYINVR}               = $RAYINVR;
	$Project->{_SURFACE}               = $SURFACE;
	$Project->{_TEMP_DATA_GEOMAPS}     = $TEMP_DATA_GEOMAPS;
	$Project->{_TEMP_DATA_SEISMIC}     = $TEMP_DATA_SEISMIC;
	$Project->{_TEMP_DATA_SEISMIC_SU}  = $TEMP_DATA_SEISMIC_SU;
	$Project->{_TEMP_FAST_TOMO}        = $TEMP_FAST_TOMO;
	$Project->{_WELL}                  = $WELL;

	return ();
}

sub date {
    _basic_dirs();
    return $Project->{_date};
}

sub CPP_SEISMIC {
    _set_dirs();
    return $Project->{_CPP_SEISMIC};
}

sub DATA_GAMMA_WELL {
    _set_dirs();
    return $Project->{_DATA_GAMMA_WELL};
}

sub DATA_GAMMA_WELL_TXT {
    _set_dirs();
    return $Project->{_DATA_GAMMA_WELL_TXT};
}

sub DATA_GEOMAPS {
    _set_dirs();
    return $Project->{_DATA_GEOMAPS};
}

sub DATA_GEOMAPS_BIN {
    _set_dirs();
    return $Project->{_DATA_GEOMAPS_BIN};
}

sub DATA_GEOMAPS_GOOGLE {
    _set_dirs();
    return $Project->{_DATA_GEOMAPS_GOOGLE};
}

sub DATA_GEOMAPS_TEXT {
    _set_dirs();
    return $Project->{_DATA_GEOMAPS_TEXT};
}

sub DATA_GEOMAPS_TOPO {
    _set_dirs();
    return $Project->{_DATA_GEOMAPS_TOPO};
}

sub DATA_GEOTECH_WELL_TXT {
    _set_dirs();
    return $Project->{_DATA_GEOTECH_WELL_TXT};
}

sub DATA_GEOTECH_WELL_XL {
    _set_dirs();
    return $Project->{_DATA_GEOTECH_WELL_XL};
}


sub DATA_RESISTIVITY_SURFACE {
    _set_dirs();
    return $Project->{_DATA_RESISTIVITY_SURFACE};
}

sub DATA_RESISTIVITY_SURFACE_TXT {
	_set_dirs();
	my $DATA_RESISTIVITY_SURFACE_TXT =
	  $Project->{_DATA_RESISTIVITY_SURFACE_TXT};
	return ($DATA_RESISTIVITY_SURFACE_TXT);
}

sub DATA_RESISTIVITY_WELL {
    _set_dirs();
    return $Project->{_DATA_RESISTIVITY_WELL};
}

sub DATA_RESISTIVITY_WELL_TXT {
    _set_dirs();
    return $Project->{_DATA_RESISTIVITY_WELL_TXT};
}

sub DATA_SEISMIC_BIN {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_BIN};
}

sub DATA_SEISMIC_DAT {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_DAT};
}

sub DATA_SEISMIC_ININT {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_ININT};
}

sub DATA_SEISMIC_MATLAB {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_MATLAB};
}

sub DATA_SEISMIC_XL {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_XL};
}

sub GEOMAPS_IMAGES {
    _set_dirs();
    return $Project->{_GEOMAPS_IMAGES};
}

sub GEOMAPS_IMAGES_JPEG {
    _set_dirs();
    return $Project->{_GEOMAPS_IMAGES_JPEG};
}

sub GEOMAPS_IMAGES_PNG {
    _set_dirs();
    return $Project->{_GEOMAPS_IMAGES_PNG};
}

sub GEOMAPS_IMAGES_TIF {
    _set_dirs();
    return $Project->{_GEOMAPS_IMAGES_TIF};
}

sub GEOMAPS_IMAGES_PS {
    _set_dirs();
    return $Project->{_GEOMAPS_IMAGES_PS};
}


sub HOME {
    _set_dirs();
    return $Project->{_HOME};
}

sub PROJECT_HOME {
    _set_dirs();
    return $Project->{_PROJECT_HOME};
}

sub GMT_SEISMIC {
    _set_dirs();
    return $Project->{_GMT_SEISMIC};
}

sub GMT_GEOMAPS {
    _set_dirs();
    return $Project->{_GMT_GEOMAPS};
}

sub GOOGLE_GEOMAPS {
    _set_dirs();
    return $Project->{_GOOGLE_GEOMAPS};
}

sub GRASS_GEOMAPS {
    _set_dirs();
    return $Project->{_GRASS_GEOMAPS};
}


sub DATA_SEISMIC {
    _set_dirs();
    return $Project->{_DATA_SEISMIC};
}

sub DATA_SEISMIC_PASSCAL_SEGY {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_PASSCAL_SEGY};
}

sub DATA_SEISMIC_R {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_R};
}

sub DATA_SEISMIC_RSEIS {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_RSEIS};
}
sub DATA_SEISMIC_RSF {
	_set_dirs();

	my $DATA_SEISMIC_RSF = $Project->{_DATA_SEISMIC_RSF};

	$control->set_infection($DATA_SEISMIC_RSF);
	$DATA_SEISMIC_RSF = $control->get_ticksBgone;

	return ($DATA_SEISMIC_RSF);
}

sub DATA_SEISMIC_SAC {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SAC};
}

sub DATA_SEISMIC_SEG2 {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SEG2};
}

sub DATA_SEISMIC_SEGB {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SEGB};
}

sub DATA_SEISMIC_SEGD {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SEGD};
}

sub DATA_SEISMIC_SEGY {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SEGY};
}

sub DATA_SEISMIC_SEGY_RAW {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SEGY_RAW};
}

sub DATA_SEISMIC_SIERRA_SEGY {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SIERRA_SEGY};
}

sub DATA_SEISMIC_SU {
	_set_dirs();

	my $DATA_SEISMIC_SU = $Project->{_DATA_SEISMIC_SU};

	control->set_infection($DATA_SEISMIC_SU);
	$DATA_SEISMIC_SU = $control->get_ticksBgone;

	return ($DATA_SEISMIC_SU);
}

sub DATA_SEISMIC_SU_RAW {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_SU_RAW};
}

sub DATA_SEISMIC_TXT {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_TXT};
}

sub DATA_SEISMIC_VEL {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_VEL};
}

sub DATABASE_SEISMIC_SQLITE {
    _set_dirs();
    return $Project->{_DATABASE_SEISMIC_SQLITE};
}

sub DATA_SEISMIC_WELL {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_WELL};
}

sub DATA_SEISMIC_WELL_SYNSEIS {
    _set_dirs();
    return $Project->{_DATA_SEISMIC_WELL_SYNSEIS};
}


sub FAST_TOMO {
    _set_dirs();
    return $Project->{_FAST_TOMO};
}

sub GEOPSY {
    _set_dirs();
    return $Project->{_GEOPSY};
}

sub GEOPSY_EARTH_MODEL {
    _set_dirs();
    return $Project->{_GEOPSY_EARTH_MODEL};
}

sub GEOPSY_FORWARD_MODEL {
    _set_dirs();
    return $Project->{_GEOPSY_FORWARD_MODEL};
}

sub GEOPSY_MAKEUP {
    _set_dirs();
    return $Project->{_GEOPSY_MAKEUP};
}

sub GEOPSY_PARAMS {
    _set_dirs();
    return $Project->{_GEOPSY_PARAMS};
}

sub GEOPSY_PICKS {
    _set_dirs();
    return $Project->{_GEOPSY_PICKS};
}

sub GEOPSY_PICKS_RAW {
    _set_dirs();
    return $Project->{_GEOPSY_PICKS_RAW};
}

sub GEOPSY_PROFILES {
    _set_dirs();
    return $Project->{_GEOPSY_PROFILES};
}

sub GEOPSY_TARGETS {
    _set_dirs();
    return $Project->{_GEOPSY_TARGETS};
}


sub ISOLA {
    _set_dirs();
    return $Project->{_ISOLA};
}


sub LIBRE_IMPRESS_SEISMIC {
    _set_dirs();
    return $Project->{_LIBRE_IMPRESS_SEISMIC};
}

sub C_SEISMIC {
    _set_dirs();
    return $Project->{_C_SEISMIC};
}

sub MADAGASCAR {
    _set_dirs();
    return $Project->{_MADAGASCAR};
}

sub MATLAB_GEOMAPS {
    _set_dirs();
    return $Project->{_MATLAB_GEOMAPS};
}

sub MATLAB_SEISMIC {
    _set_dirs();
    return $Project->{_MATLAB_SEISMIC};
}

sub MATLAB_WELL {
    _set_dirs();
    return $Project->{_MATLAB_WELL};
}

sub MMODPG {
    _set_dirs();
    return $Project->{_MMODPG};
}

sub IMMODPG {
    _set_dirs();
    return $Project->{_IMMODPG};
}

sub IMMODPG_INVISIBLE {
    _set_dirs();
    return $Project->{_IMMODPG_INVISIBLE};
}

sub MOD2D_TOMO {
    _set_dirs();
    return $Project->{_MOD2D_TOMO};
}

sub PL_GEOMAPS {
    _set_dirs();
    return $Project->{_PL_GEOMAPS};
}


sub PL_RESISTIVITY_SURFACE {
    _set_dirs();
    return $Project->{_PL_RESISTIVITY_SURFACE};
}

sub PL_SEISMIC {
	_set_dirs();
	my $PL_SEISMIC_h = $Project->{_PL_SEISMIC};
	control->set_infection($PL_SEISMIC_h);
	my $PL_SEISMIC = $control->get_ticksBgone;

	# print ("\nProject_config, PL_SEISMIC,PL_SEISMIC: $PL_SEISMIC\n");
	return ($PL_SEISMIC);
}

sub PL_SEISMIC_SPECFEM2D {
    _set_dirs();
    return $Project->{_PL_SEISMIC_SPECFEM2D};
}

sub PY_SEISMIC {
	_set_dirs();
	my $PY_SEISMIC_h = $Project->{_PY_SEISMIC};
	control->set_infection($PY_SEISMIC_h);
	my $PY_SEISMIC = $control->get_ticksBgone;

	# print ("\nProject_config, PY_SEISMIC,PY_SEISMIC: $PY_SEISMIC\n");
	return ($PY_SEISMIC);
}

sub PL_WELL {
    _set_dirs();
    return $Project->{_PL_WELL};
}


sub RESISTIVITY_SURFACE {
    _set_dirs();
    return $Project->{_RESISTIVITY_SURFACE};
}

sub R_GAMMA_WELL {
    _set_dirs();
    return $Project->{_R_GAMMA_WELL};
}

sub R_RESISTIVITY_SURFACE {
    _set_dirs();
    return $Project->{_R_RESISTIVITY_SURFACE};
}

sub R_RESISTIVITY_WELL {
    _set_dirs();
    return $Project->{_R_RESISTIVITY_WELL};
}

sub R_SEISMIC {
    _set_dirs();
    return $Project->{_R_SEISMIC};
}

sub R_WELL {
    _set_dirs();
    return $Project->{_R_WELL};
}


sub SH_SEISMIC {
    _set_dirs();
    return $Project->{_SH_SEISMIC};
}


sub PS_SEISMIC {
    _set_dirs();
    return $Project->{_PS_SEISMIC};
}

sub PS_WELL {
    _set_dirs();
    return $Project->{_PS_WELL};
}

sub RAYINVR {
    _set_dirs();
    return $Project->{_RAYINVR};
}

sub SURFACE {
    _set_dirs();
    return $Project->{_SURFACE};
}

sub TEMP_DATA_GEOMAPS {
    _set_dirs();
    return $Project->{_TEMP_DATA_GEOMAPS};
}

sub TEMP_DATA_SEISMIC {
    _set_dirs();
    return $Project->{_TEMP_DATA_SEISMIC};
}

sub TEMP_DATA_SEISMIC_SU {
    _set_dirs();
    return $Project->{_TEMP_DATA_SEISMIC_SU};
}

sub TEMP_FAST_TOMO {
    _set_dirs();
    return $Project->{_TEMP_FAST_TOMO};
}

sub WELL {
    _set_dirs();
    return $Project->{_WELL};
}

=head2 Creates necessary directories
=cut

sub make_local_dirs {

	my $PROJECT_HOME = $Project->{_PROJECT_HOME};
	
#	print("Project_config,L2633,$PROJECT_HOME\n");
	$manage_dirs_by->make_dir($PROJECT_HOME);

	my $DATA_GEOMAPS        = $Project->{_DATA_GEOMAPS};
	my $DATA_GEOMAPS_GOOGLE = $Project->{_DATA_GEOMAPS_GOOGLE};	
	my $DATA_GEOMAPS_TEXT   = $Project->{_DATA_GEOMAPS_TEXT};
	my $DATA_GEOMAPS_TOPO   = $Project->{_DATA_GEOMAPS_TOPO};
	my $DATA_SEISMIC_MATLAB = $Project->{_DATA_SEISMIC_MATLAB};
	my $DATA_SEISMIC_XL     = $Project->{_DATA_SEISMIC_XL};
	my $GEOMAPS_IMAGES      = $Project->{_GEOMAPS_IMAGES};
	my $GEOMAPS_BIN         = $Project->{_DATA_GEOMAPS_BIN};
	my $GEOMAPS_IMAGES_JPEG = $Project->{_GEOMAPS_IMAGES_JPEG};
	my $GEOMAPS_IMAGES_PNG  = $Project->{_GEOMAPS_IMAGES_PNG};
	my $GEOMAPS_IMAGES_TIF  = $Project->{_GEOMAPS_IMAGES_TIF};
	my $GEOMAPS_IMAGES_PS   = $Project->{_GEOMAPS_IMAGES_PS};
	my $GEOPSY              = $Project->{_GEOPSY};
	my $GEOPSY_EARTH_MODEL  = $Project->{_GEOPSY_EARTH_MODEL};
	my $GEOPSY_FORWARD_MODEL = $Project->{_GEOPSY_FORWARD_MODEL};
	my $GEOPSY_MAKEUP       = $Project->{_GEOPSY_MAKEUP};
	my $GEOPSY_PARAMS       = $Project->{_GEOPSY_PARAMS};
	my $GEOPSY_PICKS        = $Project->{_GEOPSY_PICKS};
	my $GEOPSY_PICKS_RAW    = $Project->{_GEOPSY_PICKS_RAW};
	my $GEOPSY_PROFILES     = $Project->{_GEOPSY_PROFILES};
	my $GEOPSY_TARGETS      = $Project->{_GEOPSY_TARGETS};

	my $GMT_GEOMAPS    = $Project->{_GMT_GEOMAPS};
	my $GOOGLE_GEOMAPS = $Project->{_GOOGLE_GEOMAPS};
	my $GRASS_GEOMAPS  = $Project->{_GRASS_GEOMAPS};
	my $GMT_SEISMIC    = $Project->{_GMT_SEISMIC};

	my $PL_GEOMAPS        = $Project->{_PL_GEOMAPS};
	my $TEMP_DATA_GEOMAPS = $Project->{_TEMP_DATA_GEOMAPS};

	my $MADAGASCAR = $Project->{_MADAGASCAR};

	my $MATLAB_GEOMAPS = $Project->{_MATLAB_GEOMAPS};

	my $MATLAB_SEISMIC = $Project->{_MATLAB_SEISMIC};

	my $MATLAB_WELL = $Project->{_MATLAB_WELL};

	my $PL_RESISTIVITY_SURFACE = $Project->{_PL_RESISTIVITY_SURFACE};

	my $SH_SEISMIC = $Project->{_SH_SEISMIC};

	my $R_SEISMIC      = $Project->{_R_SEISMIC};
	my $DATA_SEISMIC_R = $Project->{_DATA_SEISMIC_R};

	if ( $Project->{_geomaps_is_selected} ) {
		$manage_dirs_by->make_dir($DATA_GEOMAPS);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES_JPEG);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES_PNG);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES_PS);
		$manage_dirs_by->make_dir($DATA_GEOMAPS_GOOGLE);		
		$manage_dirs_by->make_dir($DATA_GEOMAPS_TEXT);
		$manage_dirs_by->make_dir($PL_GEOMAPS);
	}

	if ( $Project->{_geopsy_is_selected} ) {
		$manage_dirs_by->make_dir($GEOPSY);
		$manage_dirs_by->make_dir($GEOPSY_MAKEUP);
		$manage_dirs_by->make_dir($GEOPSY_PARAMS);
		$manage_dirs_by->make_dir($GEOPSY_PICKS);
		$manage_dirs_by->make_dir($GEOPSY_PICKS_RAW);
		$manage_dirs_by->make_dir($GEOPSY_PROFILES);
		$manage_dirs_by->make_dir($GEOPSY_TARGETS);
	}

	if ( $Project->{_grass_is_selected} ) {
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES_JPEG);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES_PNG);
		$manage_dirs_by->make_dir($GEOMAPS_IMAGES_PS);
		$manage_dirs_by->make_dir($PL_GEOMAPS);
	}

	if ( $Project->{_r_is_selected} ) {
		$manage_dirs_by->make_dir($R_SEISMIC);
		$manage_dirs_by->make_dir($DATA_SEISMIC_R);
	}


if ( $Project->{_madagascar_is_selected} ) {

    $manage_dirs_by->make_dir($MADAGASCAR);

    my $DATA_SEISMIC_RSF =
        $Project->{_DATA_SEISMIC_RSF};

    $manage_dirs_by->make_dir($DATA_SEISMIC_RSF);
}

	if ( $Project->{_matlab_is_selected} ) {
		$manage_dirs_by->make_dir($MATLAB_SEISMIC);
		$manage_dirs_by->make_dir($DATA_SEISMIC_MATLAB);
	}

	if ( $Project->{_matlab_is_selected} && $Project->{_geomaps_is_selected} ) {
		$manage_dirs_by->make_dir($MATLAB_GEOMAPS);
	}

	$manage_dirs_by->make_dir($SH_SEISMIC);

	my $WELL    = $Project->{_WELL};

	$manage_dirs_by->make_dir($WELL);


	my $PS_WELL = $Project->{_PS_WELL};


	my $DATA_SEISMIC = $Project->{_DATA_SEISMIC};

	my $PS_SEISMIC            = $Project->{_PS_WELL};
	my $LIBRE_IMPRESS_SEISMIC = $Project->{_LIBRE_IMPRESS_SEISMIC};
	my $PL_SEISMIC            = $Project->{_PL_SEISMIC};
	my $PL_SEISMIC_SPECFEM2D  = $Project->{_PL_SEISMIC_SPECFEM2D};
	my $PY_SEISMIC            = $Project->{_PY_SEISMIC};


	$manage_dirs_by->make_dir($LIBRE_IMPRESS_SEISMIC);
	$manage_dirs_by->make_dir($PS_SEISMIC);
    $manage_dirs_by->make_dir($PS_WELL);

	my $DATA_SEISMIC_SEG2 = $Project->{_DATA_SEISMIC_SEG2};
	my $DATA_SEISMIC_SEGB = $Project->{_DATA_SEISMIC_SEGB};
	my $DATA_SEISMIC_SEGD = $Project->{_DATA_SEISMIC_SEGD};

	$manage_dirs_by->make_dir($DATA_SEISMIC_SEG2);
	$manage_dirs_by->make_dir($DATA_SEISMIC_SEGB);

	$manage_dirs_by->make_dir($DATA_SEISMIC_SEGD);
	
	$manage_dirs_by->make_dir($DATA_SEISMIC_XL);	


	if ( $Project->{_gmt_is_selected} ) {
		$manage_dirs_by->make_dir($GMT_GEOMAPS);
	}

	if ( $Project->{_grass_is_selected} ) {
		$manage_dirs_by->make_dir($GRASS_GEOMAPS);
	}
	
	if ( $Project->{_geomaps_is_selected} ) {
		$manage_dirs_by->make_dir($GOOGLE_GEOMAPS);
	}

	my $DATABASE_SEISMIC_SQLITE = $Project->{_DATABASE_SEISMIC_SQLITE};

	if ( $Project->{_sqlite_is_selected} ) {
		$manage_dirs_by->make_dir($DATABASE_SEISMIC_SQLITE);
	}

	my $MMODPG            = $Project->{_MMODPG};
	my $IMMODPG_INVISIBLE = $Project->{_IMMODPG_INVISIBLE};

	# if ( $Project->{_mmodpg_is_selected} ) {

	# 	print("Project_config,IMMODPG= $MMODPG\n");
	# 	$manage_dirs_by->make_dir($MMODPG);
	# 	$manage_dirs_by->make_dir($IMMODPG_INVISIBLE);

	# }

	my $IMMODPG = $Project->{_IMMODPG};

	if ( $Project->{_immodpg_is_selected} ) {

		$manage_dirs_by->make_dir($IMMODPG);
		$manage_dirs_by->make_dir($IMMODPG_INVISIBLE);

	}

	my $TEMP_FAST_TOMO = $Project->{_TEMP_FAST_TOMO};

	my $ISOLA = $Project->{_ISOLA};

	$manage_dirs_by->make_dir($PL_RESISTIVITY_SURFACE);

	$manage_dirs_by->make_dir($PL_SEISMIC);
	$manage_dirs_by->make_dir($PL_SEISMIC_SPECFEM2D);

	$manage_dirs_by->make_dir($PY_SEISMIC);

	my $DATA_SEISMIC_SEGY     = $Project->{_DATA_SEISMIC_SEGY};
	my $DATA_SEISMIC_SEGY_RAW = $Project->{_DATA_SEISMIC_SEGY_RAW};

	$manage_dirs_by->make_dir($DATA_SEISMIC_SEGY);

	my $DATA_SEISMIC_PASSCAL_SEGY = $Project->{_DATA_SEISMIC_PASSCAL_SEGY};

	my $DATA_SEISMIC_SIERRA_SEGY = $Project->{_DATA_SEISMIC_SIERRA_SEGY};

	my $DATA_SEISMIC_SAC = $Project->{_DATA_SEISMIC_SAC};

	my $DATA_SEISMIC_SU      = $Project->{_DATA_SEISMIC_SU};
	my $DATA_SEISMIC_SU_RAW  = $Project->{_DATA_SEISMIC_SU_RAW};
	my $TEMP_DATA_SEISMIC_SU = $Project->{_TEMP_DATA_SEISMIC_SU};

	$manage_dirs_by->make_dir($DATA_SEISMIC_SU);
	$manage_dirs_by->make_dir($DATA_SEISMIC_SEGY_RAW);
	$manage_dirs_by->make_dir($DATA_SEISMIC_SU_RAW);

	my $DATA_SEISMIC_TXT = $Project->{_DATA_SEISMIC_TXT};

	$manage_dirs_by->make_dir($DATA_SEISMIC_TXT);
	$manage_dirs_by->make_dir($DATA_SEISMIC_XL);	

	my $DATA_SEISMIC_BIN = $Project->{_DATA_SEISMIC_BIN};

	$manage_dirs_by->make_dir($DATA_SEISMIC_BIN);

	my $R_RESISTIVITY_SURFACE    = $Project->{_R_RESISTIVITY_SURFACE};
	my $DATA_RESISTIVITY_SURFACE = $Project->{_DATA_RESISTIVITY_SURFACE};
	my $DATA_RESISTIVITY_SURFACE_TXT =
	  $Project->{_DATA_RESISTIVITY_SURFACE_TXT};

	$manage_dirs_by->make_dir($DATA_RESISTIVITY_SURFACE);
	$manage_dirs_by->make_dir($DATA_RESISTIVITY_SURFACE_TXT);

	my $R_RESISTIVITY_WELL        = $Project->{_R_RESISTIVITY_WELL};
	my $DATA_RESISTIVITY_WELL     = $Project->{_DATA_RESISTIVITY_WELL};
	my $DATA_RESISTIVITY_WELL_TXT = $Project->{_DATA_RESISTIVITY_WELL_TXT};

	$manage_dirs_by->make_dir($PL_RESISTIVITY_SURFACE);

	my $DATA_GEOTECH_WELL_TXT = $Project->{_DATA_GEOTECH_WELL_TXT};
	$manage_dirs_by->make_dir($DATA_GEOTECH_WELL_TXT);
	
	my $DATA_GEOTECH_WELL_XL = $Project->{_DATA_GEOTECH_WELL_XL};
	$manage_dirs_by->make_dir($DATA_GEOTECH_WELL_XL);

	my $DATA_SEISMIC_WELL_SYNSEIS = $Project->{_DATA_SEISMIC_WELL_SYNSEIS};
	$manage_dirs_by->make_dir($DATA_SEISMIC_WELL_SYNSEIS);

	return ();
}


=head2 sub get_max_index

max index = number of input variables -1

=cut

sub get_max_index {
	my ($self) = @_;

	my $max_index = 15;

	return ($max_index);
}

=head2 sub update_configuration_files

	saves the configuration file to:
		./L_SU/configuration/active/Project.config
	saves the configuration file to:
		 ./L_SU/configuration/Project_name/Project.config

=cut

sub update_configuration_files {
    my ($self) = @_;

    my $home = _get_home();
    my $active = _get_ACTIVE_PROJECT();
    my $source = File::Spec->catfile($active, 'Project.config');
    croak "Active configuration not found: $source" unless -f $source;

    my ($names, $values) = $readfiles->configs($source);
    croak "Invalid configuration: $source"
        unless ref($values) eq 'ARRAY';

    my $project_site = defined($values->[2]) && length($values->[2])
        ? $values->[2]
        : $var->{_no_dir};

    $dirs->set_path($project_site);
    my $project_name = $dirs->get_last_dirInpath();
    $control->set_infection($project_name);
    $project_name = $control->get_ticksBgone();

    croak 'Cannot determine project name' unless defined($project_name) && length($project_name);
    my $destination_dir = File::Spec->catdir($home, '.L_SU', 'configuration', $project_name);
    $manage_dirs_by->make_dir($destination_dir);
    my $destination = File::Spec->catfile($destination_dir, 'Project.config');
    copy($source, $destination)
        or croak "Cannot copy $source to $destination: $!";
    return ();
}

1;