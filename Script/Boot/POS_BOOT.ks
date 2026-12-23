// DOEVENT aborts the boot when the event is missing, so check first.
if core:hasevent("Open Terminal") { core:doevent("Open Terminal"). }
switch to 0.
set CONFIG:IPU to 2000.
print("POS Ready").
runpath("0:/pos.ks").
