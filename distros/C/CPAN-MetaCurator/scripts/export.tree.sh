#!/bin/bash

clear
cd $HOME/perl.modules/CPAN-MetaCurator/

scripts/zap.log.sh
time scripts/export.tree.pl -log_level warn -include_packages $INCLUDE_PACKAGES

declare -x SOURCE=html/cpan.metacurator.tree.html
declare -x DEST=~/savage.net.au/misc

cp $SOURCE $DEST
echo 1. Copied $SOURCE to $DEST

declare -x SOURCE=html/cpan.metacurator.help.html
declare -x DEST=~/savage.net.au/misc

cp $SOURCE $DEST
echo 2. Copied $SOURCE to $DEST

declare -x SOURCE=~/savage.net.au/misc/cpan.metacurator.tree.html
declare -x DEST=$DH/misc

cp $SOURCE $DEST
echo 3. Copied $SOURCE to $DEST
