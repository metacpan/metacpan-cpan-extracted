#!/bin/bash

echo Takes about 16 secs to run

cd $HOME/perl.modules/CPAN-MetaCurator

scripts/drop.tables.pl
scripts/create.tables.pl

time scripts/populate.sqlite.tables.pl -log_level debug
