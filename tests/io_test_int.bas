10 PRINT "Testing File I/O with Integers"
20 LET VAL = 123
30 PRINT VAL
SAVE "persist_int.bas"
NEW
LOAD "persist_int.bas"
LIST
RUN
BYE
