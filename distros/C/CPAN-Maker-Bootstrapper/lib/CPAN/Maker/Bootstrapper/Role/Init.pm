package CPAN::Maker::Bootstrapper::Role::Init;

use strict;
use warnings;

use CLI::Simple::Constants qw(:booleans);
use CPAN::Maker::Bootstrapper::Constants qw(:all);
use Cwd qw(abs_path getcwd);
use Data::Dumper;
use English qw(-no_match_vars);
use File::ShareDir qw(dist_dir);
use Scalar::Util qw(looks_like_number);

use Role::Tiny;

########################################################################
sub init {
########################################################################
  my ($self) = @_;

  my ($dist) = split /[.]/xsm, 'CPAN::Maker::Bootstrapper';
  $dist =~ s/::/-/xmsg;

  $self->set_dist_dir( dist_dir($dist) );

  my $reader = $self->_init_config;
  my $config = $reader->get_config;

  foreach my $section ( keys %{ $config // {} } ) {
    next if $section eq 'cpan-maker';

    foreach my $option ( keys %{ $config->{$section} } ) {
      my $name = sprintf '%s_%s', $section, $option;
      $name =~ s/-/_/gxsm;

      my $setter = 'set_' . $name;
      my $getter = 'get_' . $name;

      next if !$self->can($setter) || exists $self->options->{$name};

      my $value = $config->{$section}{$option};

      if ( $value !~ /^"/xsm && looks_like_number $value ) {
        $value += 0;
      }
      elsif ( $value =~ /^true$/i ) {
        $value = 1;
      }
      elsif ( $value =~ /^false$/i ) {
        $value = 0;
      }

      $value =~ s/^"(.*)"$/$1/xsm;

      $self->$setter($value);
    }
  }

  my $basedir = $self->get_basedir;

  die sprintf "ERROR: basedir [%s] is not a directory\n", $basedir
    if $basedir && !-d $basedir;

  $basedir //= abs_path(getcwd);
  $self->set_basedir( abs_path($basedir) );

  my $importdir = $self->get_import // [];
  $self->set_import($importdir);

  $self->set_max_diff_files( $self->get_max_diff_files // $MAX_DIFF_FILES );

  if ( $self->get_color ) {
    my $color = eval {
      require Term::ANSIColor;
      Term::ANSIColor->import('colored');
      return $TRUE;
    };

    $self->set_color($color);
  }

  return;
}

########################################################################
sub _init_config {
########################################################################
  my ($self) = @_;

  require CPAN::Maker::Bootstrapper::ConfigReader;

  my $reader = eval { CPAN::Maker::Bootstrapper::ConfigReader->new( $self->get_config ); };

  if ( !$reader ) {
    my $error = $EVAL_ERROR;

    # you don't need to have one
    if ( $error !~ /no\sconfiguration\sfile/xsm ) {
      warn "WARNING: could not load the configuration, using defaults\n$error";
    }

    $reader = CPAN::Maker::Bootstrapper::ConfigReader->new_empty;
  }

  $self->set_reader($reader);

  $self->set_config( $reader->get_config_file );

  {  # the one legit and allowable use of postfix if!
    ## no critic (ProhibitPostfixControls)
    $self->set_username( $reader->user_name // q{} )
      if !$self->get_username;

    $self->set_email( $reader->user_email // q{} )
      if !$self->get_email;

    $self->set_github_user( $reader->user_github )
      if !$self->get_github_user;

    $self->set_resources( $reader->cpan_maker_resources )
      if !$self->get_resources;

    $self->set_basedir( $reader->cpan_maker_basedir )
      if !$self->get_basedir;
  }

  return $reader;
}

1;

__END__
