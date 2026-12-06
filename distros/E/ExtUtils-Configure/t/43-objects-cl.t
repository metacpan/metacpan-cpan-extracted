use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();
use ExtUtils::Configure::Rules ();

{
    package FakeMM;
    sub new { return bless {}, shift }
    sub c_o { return ".c\$(OBJ_EXT) :\n\t\$(CCCMD) \$(CCCDLFLAGS) -iwithsysroot \"\$(PERL_INC)\" \$(DEFINE) \$*.c\n" }
    sub oneliner { return "PERL @{ $_[2] } -e '$_[1]' --" }
}
{
    package OldMM;
    our @ISA = ('FakeMM');
    sub c_o { return '' }
}

my $dir = Fixture::xs_dist();

sub text {
    my ($mm, %given) = @_;
    return Fixture::in_dir($dir, sub {
        my $plan = ExtUtils::Configure::Rules::plan(
            args => { NAME => 'Some::Dist' },
            own  => { objects => ['src/*.c'] },
            %given,
        );
        return ExtUtils::Configure::Rules::postamble($mm, $plan);
    });
}

{
    my $text = text(FakeMM->new, config => { cc => 'cl' });
    like($text, qr/^\t.* src\/a\.c -Fosrc\/a\$\(OBJ_EXT\)$/m, 'under cl a rule names its object with -Fo');
    like($text, qr/^\t.* src\/b\.c -Fosrc\/b\$\(OBJ_EXT\)$/m, 'each of them');
    unlike($text, qr/ -o /, 'and none with -o');
}

{
    my $text = text(FakeMM->new, config => { cc => 'cc' });
    like($text, qr/^\t\$\(CCCMD\) \$\(CCCDLFLAGS\) -iwithsysroot "\$\(PERL_INC\)" \$\(DEFINE\) src\/a\.c -o src\/a\$\(OBJ_EXT\)$/m,
        "the command is MakeMaker's own for a .c file, with the source and the object put in");
    unlike($text, qr/"-I\$\(PERL_INC\)"/, 'so where MakeMaker says -iwithsysroot, no rule says -I');
}

{
    my $text = text(OldMM->new, config => { cc => 'cc' });
    like($text, qr/^\t\$\(CCCMD\) \$\(CCCDLFLAGS\) "-I\$\(PERL_INC\)" \$\(PASTHRU_DEFINE\) \$\(DEFINE\) src\/a\.c -o /m,
        'a MakeMaker that gives no such rule gets the plain line');
}

done_testing;
