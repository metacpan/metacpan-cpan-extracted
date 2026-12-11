package Steriol::Encoder::XS;
# A stand-in XS backend for t/10-backend.t: the PP code under another name.
use v5.36;
require Steriol::Encoder::PP;
our @ISA = ('Steriol::Encoder::PP');
1;
