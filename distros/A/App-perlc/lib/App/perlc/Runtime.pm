package App::perlc::Runtime;

use strict;
use warnings;

use lib ();

use App::perlc::LibPath;
use App::perlc::Plugin;
use App::perlc::PluginRuntime;
use App::perlc::RelativeFile;
use App::perlc::Util qw(
    lazy_confess
    perl_pkg_to_file
);

# Checked process's side of perlc, without App::perlc: the generated script's
# hooks
#
#     my $perlc = App::perlc::Runtime->new(
#         script_file   => $script_file,
#         lib_dir       => $lib_dir,
#         given_lib_dir => $given_lib_dir,
#         package_count => $package_count,
#         hooks         => \@hooks,
#         plugins       => \@plugins,
#     );
#     $perlc->on_runtime_setup;

# Generated script's line using a package
my $USE_LINE_RE = qr/\ABEGIN [ ] [{] [^}]* [}] [ ] use [ ] (\S+) [ ] \(\);/x;

# Hooks the checked process calls; plugins listing one are written into the
# generated script.  on_runtime_require called by the require override,
# installed only when a plugin lists it.
sub RUNTIME_HOOKS {
    return qw(
        on_runtime_setup
        on_runtime_namespace_start
        on_runtime_preprocess_use
        on_runtime_require
        on_runtime_postprocess_use
        on_runtime_finish
    );
}

# script_file: generated script's full path, as the check changes directory.
# lib_dir: real path, as the build found it; given_lib_dir: as given, for
# messages.  hooks: those the plugins list, as the build found them, since their classes
# load only here.  plugins: instances the build stored, in hook call order;
# each becomes its class's instance
sub new {
    my ( $class, %args ) = @_;

    my $script_file   = delete $args{script_file}   or lazy_confess('script_file is required');
    my $lib_dir       = delete $args{lib_dir}       or lazy_confess('lib_dir is required');
    my $given_lib_dir = delete $args{given_lib_dir} or lazy_confess('given_lib_dir is required');
    my $hooks         = delete $args{hooks}         or lazy_confess('hooks is required');
    my $plugins       = delete $args{plugins}       or lazy_confess('plugins is required');

    # Can be 0
    my $package_count = delete $args{package_count};
    lazy_confess('package_count is required') if !defined $package_count;

    lazy_confess("Unrecognized parameters: @{[ keys %args ]}") if keys %args;

    # Unbuffer STDOUT, so it keeps its order with STDERR in a pipe or CI log
    $| = 1;    ## no critic (ProhibitPunctuationVars RequireLocalizedPunctuationVars) for the whole process

    App::perlc::LibPath::set_lib_path( given_lib_path => $given_lib_dir, lib_path => $lib_dir );

    # Lib dir in @INC, so custom plugins load
    lib->import( App::perlc::LibPath::lib_path() );

    my $runtime = bless {    #
        script_file      => $script_file,
        plugins_for_hook => { map { $_ => [] } RUNTIME_HOOKS() },
    }, $class;

    my %is_listed_hook = map { $_ => 1 } @$hooks;

    # Before plugins load, so what they load, such as parent.pm, compiles with it
    if ( $is_listed_hook{on_runtime_require} ) {
        if ( defined &CORE::GLOBAL::require ) {
            die "A plugin's on_runtime_require hook can't be called, as something already overrides CORE::GLOBAL::require.\n";
        }

        *CORE::GLOBAL::require = sub {
            my $file = @_ ? $_[0] : $_;    # Bare require: before 5.16, given no argument (perl #78260)

            $runtime->on_runtime_require($file);

            return CORE::require($file);
        };
    }

    App::perlc::Plugin->set_runtime( App::perlc::PluginRuntime->new( package_count => $package_count ) );

    for my $plugin (@$plugins) {
        my $plugin_class = ref $plugin;

        require( perl_pkg_to_file($plugin_class) );
        $plugin_class->set_instance($plugin);

        for my $hook ( $plugin->runtime_hooks ) {
            push @{ $runtime->{plugins_for_hook}{$hook} }, $plugin;
        }
    }

    return $runtime;
}

sub on_runtime_setup {
    my $self = shift;

    $self->dispatch_hook('on_runtime_setup');

    return;
}

sub on_runtime_namespace_start {
    my ( $self, $namespace_pkg ) = @_;

    my $namespace = App::perlc::RelativeFile->new( pkg => $namespace_pkg );

    $self->dispatch_hook( 'on_runtime_namespace_start', $namespace );

    return;
}

# Package found here: relative_file_at_line must be called from generated script
sub on_runtime_preprocess_use {
    my $self = shift;

    my $file_being_checked = $self->relative_file_at_line();

    # Until on_runtime_postprocess_use, for it and on_runtime_require
    $self->{file_being_checked} = $file_being_checked;

    $self->dispatch_hook( 'on_runtime_preprocess_use', $file_being_checked );

    return;
}

# Each require, from the override.  $file as given: Foo/Bar.pm, a version, any
# path.  Only lib dir's .pm files are for plugins, with the package the test
# script is checking, undef outside its uses.
sub on_runtime_require {
    my ( $self, $file ) = @_;

    if ( $file =~ /\.pm\z/ && -f App::perlc::LibPath::lib_path() . "/$file" ) {
        my $required_file = App::perlc::RelativeFile->new( file => $file );

        $self->dispatch_hook( 'on_runtime_require', $self->{file_being_checked}, $required_file );
    }

    return;
}

# Package on_runtime_preprocess_use found; uses in the generated script never
# nest
sub on_runtime_postprocess_use {
    my $self = shift;

    my $file_being_checked = delete $self->{file_being_checked};

    die "Package not loaded @{[ $file_being_checked->pkg ]}\n" if !$INC{ $file_being_checked->file };

    $self->dispatch_hook( 'on_runtime_postprocess_use', $file_being_checked );

    return;
}

sub on_runtime_finish {
    my $self = shift;

    $self->dispatch_hook('on_runtime_finish');

    return;
}

# Call hook on each plugin listing it
sub dispatch_hook {
    my ( $self, $hook, @args ) = @_;

    for my $plugin ( @{ $self->{plugins_for_hook}{$hook} } ) {
        $plugin->$hook(@args);
    }

    return;
}

# Package used at calling line of generated script
sub relative_file_at_line {
    my $self = shift;

    my ( undef, undef, $linenum ) = caller(1);

    my $line = $self->script_lines->[ $linenum - 1 ];

    my ($pkgname) = $line =~ $USE_LINE_RE
        or die "Can't find pkg at line $linenum: $line\n";

    return App::perlc::RelativeFile->new( pkg => $pkgname );
}

sub script_lines {
    my $self = shift;

    my $script_file = $self->{script_file};

    my $script_lines = $self->{script_lines} ||= do {
        open my $fh, '<', $script_file
            or die "Can't read $script_file: $!";

        my @lines = do {
            local $/ = "\n";
            <$fh>;
        };

        close $fh
            or die "Can't close $script_file: $!";

        \@lines;
    };

    return $script_lines;
}

1;

__END__
