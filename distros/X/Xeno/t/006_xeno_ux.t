use v5.40;
use File::Spec;
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::Util qw[write_text];
#
# Xeno::UX installs a global $SIG{__DIE__} handler but it must not intercept errors that an enclosing eval (or
# compile-time module probe) is going to handle, otherwise optional dependency checks terminate the process.
my $tmp = tempdir( CLEANUP => 1 );
write_text( File::Spec->catfile( $tmp, 'CompileProbe.pm' ), <<~'END_MODULE' );
        package CompileProbe;
        sub probe {
            eval { require No::Such::Module; 1 } or return;
        }
        BEGIN { probe() }
        1;
        END_MODULE
#
my $lib    = File::Spec->rel2abs('lib');
my $script = File::Spec->catfile( $tmp, 'probe.pl' );
write_text( $script, <<~'END_SCRIPT' );
        use v5.40;
        use lib shift @ARGV;
        use lib shift @ARGV;
        use blib;
        use Xeno::UX;
        my $ux = Xeno::UX->new;
        eval { die "fail\n" };
        print "eval-caught\n" if ( $@ // '' ) =~ /fail/;
        my $ok = eval { require CompileProbe; 1 };
        print $ok ? "loaded\n" : "compile-caught\n";
        END_SCRIPT
#
open my $fh, '-|', $^X, $script, $tmp, $lib or die "Cannot spawn probe: $!\n";
my $out = do { local $/; <$fh> // '' };
close $fh;
my $status = $?;
#
is $status, 0, 'UX does not exit on evals handled by callers';
like $out,   qr[^eval-caught$]m,                    'runtime eval errors remain catchable';
like $out,   qr[^loaded$]m,                         'compile-time eval errors remain catchable';
unlike $out, qr[Locale::Maketext|No::Such::Module], 'no stray optional dependency failures';
#
done_testing;
