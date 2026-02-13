10 PRINT "Testing File I/O"
20 LET MSG = "HELLO FROM DISK"
30 PRINT MSG
SAVE "persist.bas"
NEW
LIST
LOAD "persist.bas"
LIST
RUN
BYE
