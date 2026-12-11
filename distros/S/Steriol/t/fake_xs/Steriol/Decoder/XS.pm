package Steriol::Decoder::XS;
# A stand-in XS backend for t/10-backend.t: the PP code under another name.
use v5.36;
require Steriol::Decoder::PP;
our @ISA = ('Steriol::Decoder::PP');
1;
