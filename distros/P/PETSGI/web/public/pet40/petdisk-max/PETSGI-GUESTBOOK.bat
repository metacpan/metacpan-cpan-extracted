@echo off
cd /d "%~dp0"
start "" xpet.exe -default -model 4032 -directory "." -logfile PETSGI-GUESTBOOK.log -petdiskmaxcfg PETDISK-GUESTBOOK.CFG -petdiskmaxwrite8 -petdiskmaxwrite9
