package AnyEvent::MCP::UI::Tcl;

use common::sense;
use Config ();
use File::Spec ();
use AnyEvent::Util ();

# This is executable discovery, not a graphical display test.
sub candidates {
   my ($override) = @_;
   $override = $ENV{PERL_ANYEVENT_MCP_TCLSH} unless defined $override;

   my @path = File::Spec->path;
   my $exe = $Config::Config{_exe};
   my @candidates;

   if (length $override) {
      my ($volume, $dir) = File::Spec->splitpath ($override);
      @candidates = length ($volume . $dir)
         ? $override
         : map File::Spec->catfile ($_, $override), @path;
      push @candidates, map "$_$exe", @candidates if length $exe && $override !~ /\Q$exe\E\z/i;
   } else {
      # An installed Alien runtime is intentional; otherwise use system Tcl.
      my @names = $^O eq "MSWin32"
         ? qw(tclsh tclsh90 tclsh86 tclsh9.0 tclsh8.6)
         : qw(tclsh tclsh9.0 tclsh8.6);

      @candidates = (
         (map File::Spec->catfile ($_, "alien-tclsh9$exe"),
            grep length, @Config::Config{qw(installscript installsitebin installvendorbin)}, @path),
         (map { my $name = $_ . $exe; map File::Spec->catfile ($_, $name), @path } @names),
      );
   }

   my %seen;
   grep !$seen{$_}++, map File::Spec->rel2abs ($_), grep -f && -x, @candidates
}

sub version {
   my ($exe) = @_;

   # Tcl 8.6 and 9.x have the ttk facilities we intend to use.
   # Do not initialize Tk here: even a valid runtime can lack a display.
   my $input = "puts [info patchlevel]\nexit\n";
   my ($output, $error);
   my $status = eval {
      AnyEvent::Util::run_cmd ([$exe],
         "<" => \$input, ">" => \$output, "2>" => \$error, close_all => 1,
      )->recv
   };
   return if $@ || $status || $output !~ /\A((?:8\.(?:[6-9]|\d\d+)|9\.\d+)\.\d+)\r?\n\z/;

   $1
}

sub find {
   for my $exe (candidates @_) {
      return $exe if defined scalar version $exe;
   }

   undef
}

1
