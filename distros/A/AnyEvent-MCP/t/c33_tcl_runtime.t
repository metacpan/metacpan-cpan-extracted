use common::sense;
use Test::More;
use Config ();
use File::Spec ();
use File::Temp ();
use AnyEvent::MCP::UI::Tcl ();

local $ENV{PERL_ANYEVENT_MCP_TCLSH};
delete $ENV{PERL_ANYEVENT_MCP_TCLSH};

my $dir = File::Temp::tempdir (CLEANUP => 1);
my $system = File::Spec->catfile ($dir, "tclsh$Config::Config{_exe}");
my $alien  = File::Spec->catfile ($dir, "alien-tclsh9$Config::Config{_exe}");

for ($system, $alien) {
   open my $fh, ">", $_ or die "$_: $!";
   print {$fh} "#!$^X\nprint qq(8.6.13\\n);\n";
   close $fh or die "$_: $!";
   chmod 0755, $_;
}

{
   local $ENV{PATH} = $dir;
   my @candidates = AnyEvent::MCP::UI::Tcl::candidates;
   ok scalar (grep $_ eq $alien, @candidates), "Alien in candidate list";
   is $candidates[-1], $system, "Alien precedes system runtime";
   ok $candidates[0] ne $system, "Alien runtime preferred";
   is_deeply [AnyEvent::MCP::UI::Tcl::candidates ($alien)], [$alien], "explicit path overrides discovery";

   local $ENV{PERL_ANYEVENT_MCP_TCLSH} = "alien-tclsh9";
   my @override = AnyEvent::MCP::UI::Tcl::candidates;
   if ($^O eq "cygwin") {
      # Cygwin transparently resolves executables without the .exe suffix.
      ok @override && !(grep $_ ne $alien && "$_.exe" ne $alien, @override),
         "environment override resolved in PATH";
   } else {
      is_deeply \@override, [$alien], "environment override resolved in PATH";
   }

   $ENV{PERL_ANYEVENT_MCP_TCLSH} = File::Spec->catfile ($dir, "missing");
   is_deeply [AnyEvent::MCP::UI::Tcl::candidates], [], "invalid override does not silently select another runtime";
}

SKIP: {
   skip "test executables are Perl scripts on Unix", 4 if $^O eq "MSWin32";
   local $ENV{PATH} = $dir;
   is scalar AnyEvent::MCP::UI::Tcl::version ($system), "8.6.13", "version probe";
   ok AnyEvent::MCP::UI::Tcl::find () ne $system, "Alien selected";

   open my $fh, ">", $alien or die "$alien: $!";
   print {$fh} "#!$^X\nprint qq(8.5.19\\n);\n";
   close $fh;
   ok !defined scalar AnyEvent::MCP::UI::Tcl::version ($alien), "old Tcl rejected";
   local $ENV{PERL_ANYEVENT_MCP_TCLSH} = $system;
   is AnyEvent::MCP::UI::Tcl::find (), $system, "explicit system runtime selected";
}

done_testing
