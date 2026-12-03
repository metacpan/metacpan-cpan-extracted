package inc::WeaverH1Nester;
# A replacement for Pod::Weaver::Plugin::H1Nester (of @CorePrep) which also nests
# non-pod regions, like "=begin html", under the =head1 they were written in.
# H1Nester stops collecting the content of a =head1 at the first region, so the
# region and everything after it would be moved down to [Leftovers].
#
# Pod regions ("=begin :prelude") are left at the top level, where the [Region]
# sections of weaver.ini look for them.

use Moose;
with 'Pod::Weaver::Role::Transformer';
use namespace::autoclean;
use Pod::Elemental::Selectors -all;
use Pod::Elemental::Transformer::Nester;

sub transform_document {
   my ($self, $document)= @_;
   Pod::Elemental::Transformer::Nester->new({
      top_selector => s_command([ qw(head1) ]),
      content_selectors => [
         s_flat,
         s_command([ qw(head2 head3 head4 over item back) ]),
         sub { $_[0]->isa('Pod::Elemental::Element::Pod5::Region') && !$_[0]->is_pod },
      ],
   })->transform_node($document);
   return;
}

__PACKAGE__->meta->make_immutable;
1;
