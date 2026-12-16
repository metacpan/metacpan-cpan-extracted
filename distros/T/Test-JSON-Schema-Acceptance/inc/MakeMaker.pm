package inc::MakeMaker;
use Moose;
extends 'Dist::Zilla::Plugin::MakeMaker::Awesome';
use stable 0.031 'postderef';

has remove_from_share => ( is => 'ro', isa => 'ArrayRef[Str]', required => 1 );
sub mvp_multivalue_args { qw(remove_from_share) };

around _build_share_dir_block => sub {
  my ($orig, $self) = (shift, shift);

  my @makefile_pl_lines = (<<'CODE',
{
  # inserted via inc/MakeMaker.pm
  package MY;
  sub install {
    return <<'MAKE_INSTALL'.shift->SUPER::install(@_);
CODE
    'pure_perl_install :: all',
    (map
      +("\t".'$(RM_RF) $(DESTINSTALLARCHLIB)/auto/share/dist/$(DISTNAME)'.($_ eq '.' ? '' : '/'.$_)),
      $self->remove_from_share->@*),
    '',
    'pure_site_install :: all',
    (map +("\t".'$(RM_RF) $(DESTINSTALLSITELIB)/auto/share/dist/$(DISTNAME)'.($_ eq '.' ? '' : '/'.$_)),
      $self->remove_from_share->@*),
    '',
    'pure_vendor_install :: all',
    (map  +("\t".'$(RM_RF) $(DESTINSTALLVENDORLIB)/share/auto/$(DISTNAME)'.($_ eq '.' ? '' : '/'.$_)),
      $self->remove_from_share->@*),
<<'CODE',
MAKE_INSTALL
  }
}
CODE
  );

  my $block = $self->$orig(@_);
  return [ join("\n", $block->[0], @makefile_pl_lines), $block->[1] ];
};

1;
