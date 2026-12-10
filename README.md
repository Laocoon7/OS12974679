# OS12974679 - 0x00C5FA57
This is my custom OS for the GM p01 based on my stock OS12593359. In 2004, GM updated all C5 Corvettes to either the OS12593359 or the OS12593358 depending on year. This is based off the 2000- years.

## backups
I have provided an "unmodified" OS12974679. It is my stock OS12593359 with the OS_ID changed and the Vin number cleared.

## ghidra
While setting this up, I have most of my reverse engineering project on my OS12593359 Ghidra project. As I build more and more of OS12974679, I plan to keep this more and more updated.

### ghidra/scripts
These scripts are meant for your `%userprofile%\ghidra_scripts\` and include misc tools I've used used during reverse engineering.

## vasm
vasm isn't the most supported language. I've hacked together some `.vscode` settings and batch files to make assembly easier. The main batch files sit in `vasm/` and should be all you need. `vasm/inc` holds the vasm version of the symbols in Ghidra and can be auto sorted via the included batch file. Built functions end up in `vasm/output` and this is the folder the `ghidra_script` for patching wants access to.


# Always presume the flash and the tune are completely untested, this is strictly a hobby.