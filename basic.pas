program BasicInterpreter;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes;

type
  PLine = ^TLine;
  TLine = record
    LineNum: Integer;
    Content: String;
    Next: PLine;
  end;

  EBasicError = class(Exception)
  public
    Col: Integer;
    constructor Create(Msg: String; ACol: Integer);
  end;

var
  ProgramHead: PLine;
  Variables: TStringList;
  Running: Boolean;
  Jumped: Boolean;
  NextLinePtr: PLine;
  NextStatementContent: String;
  CurrentExecutionLine: PLine;
  
  { Scanner Globals }
  ScannerLine: String;
  ScannerPos: Integer;
  Token: String;
  TokenType: (ttNone, ttNumber, ttVariable, ttKeyword, ttOperator, ttString, ttEOF, ttUnknown);
  TokenStart: Integer;

  { Loop Stack }
  type
    TLoopContext = record
      VarName: String;
      Limit: Double;
      Step: Double;
      TargetLine: PLine;
      TargetContent: String;
    end;
  
  var
    LoopStack: array[1..10] of TLoopContext;
    LoopStackTop: Integer;

constructor EBasicError.Create(Msg: String; ACol: Integer);
begin
  inherited Create(Msg);
  Col := ACol;
end;

procedure RaiseError(Msg: String; ACol: Integer);
begin
  raise EBasicError.Create(Msg, ACol);
end;

procedure NextToken;
const
  Keywords: array[1..15] of String = ('PRINT', 'LET', 'GOTO', 'IF', 'THEN', 'FOR', 'TO', 'STEP', 'NEXT', 'REM', 'LOAD', 'SAVE', 'SLEEP', 'CLS', 'SIN');
var
  i: Integer;
  UpperLine: String;
begin
  while (ScannerPos <= Length(ScannerLine)) and (ScannerLine[ScannerPos] <= ' ') do Inc(ScannerPos);
  TokenStart := ScannerPos;
  
  if ScannerPos > Length(ScannerLine) then
  begin
    Token := '';
    TokenType := ttEOF;
    Exit;
  end;

  if ScannerLine[ScannerPos] = '"' then
  begin
    TokenType := ttString;
    Inc(ScannerPos);
    Token := '';
    while (ScannerPos <= Length(ScannerLine)) and (ScannerLine[ScannerPos] <> '"') do
    begin
      Token := Token + ScannerLine[ScannerPos];
      Inc(ScannerPos);
    end;
    if ScannerPos <= Length(ScannerLine) then Inc(ScannerPos);
  end
  else if (ScannerLine[ScannerPos] in ['0'..'9']) or (ScannerLine[ScannerPos] = '.') then
  begin
    TokenType := ttNumber;
    Token := '';
    while (ScannerPos <= Length(ScannerLine)) and (ScannerLine[ScannerPos] in ['0'..'9', '.']) do
    begin
      Token := Token + ScannerLine[ScannerPos];
      Inc(ScannerPos);
    end;
  end
  else if ScannerLine[ScannerPos] in ['A'..'Z', 'a'..'z'] then
  begin
    UpperLine := UpperCase(ScannerLine);
    for i := 1 to 15 do
    begin
      if (Length(ScannerLine) - ScannerPos + 1 >= Length(Keywords[i])) and
         (Copy(UpperLine, ScannerPos, Length(Keywords[i])) = Keywords[i]) then
      begin
        { Check if this is a whole word or a valid prefix }
        if (ScannerPos + Length(Keywords[i]) > Length(ScannerLine)) or
           not (ScannerLine[ScannerPos + Length(Keywords[i])] in ['A'..'Z', 'a'..'z', '0'..'9']) or
           (Keywords[i] = 'PRINT') or (Keywords[i] = 'LET') or (Keywords[i] = 'GOTO') or 
           (Keywords[i] = 'FOR') or (Keywords[i] = 'NEXT') or (Keywords[i] = 'REM') or
           (Keywords[i] = 'LOAD') or (Keywords[i] = 'SAVE') or
           (Keywords[i] = 'SLEEP') or (Keywords[i] = 'CLS') or
           (((Keywords[i] = 'IF') or (Keywords[i] = 'THEN') or (Keywords[i] = 'TO') or (Keywords[i] = 'STEP')) and 
            (ScannerLine[ScannerPos + Length(Keywords[i])] in ['0'..'9'])) then
        begin
          Token := Keywords[i];
          ScannerPos := ScannerPos + Length(Keywords[i]);
          TokenType := ttKeyword;
          Exit;
        end;
      end;
    end;
    TokenType := ttVariable;
    Token := '';
    while (ScannerPos <= Length(ScannerLine)) and (ScannerLine[ScannerPos] in ['A'..'Z', 'a'..'z', '0'..'9']) do
    begin
      Token := Token + UpCase(ScannerLine[ScannerPos]);
      Inc(ScannerPos);
    end;
  end
  else if ScannerLine[ScannerPos] in ['+', '-', '*', '/', '=', '<', '>', '(', ')', ',', ':', ';'] then
  begin
    TokenType := ttOperator;
    Token := ScannerLine[ScannerPos];
    Inc(ScannerPos);
    if (Token = '<') and (ScannerPos <= Length(ScannerLine)) then
    begin
      if (ScannerLine[ScannerPos] = '>') or (ScannerLine[ScannerPos] = '=') then
      begin
        Token := Token + ScannerLine[ScannerPos];
        Inc(ScannerPos);
      end;
    end
    else if (Token = '>') and (ScannerPos <= Length(ScannerLine)) and (ScannerLine[ScannerPos] = '=') then
    begin
      Token := Token + ScannerLine[ScannerPos];
      Inc(ScannerPos);
    end;
  end
  else
  begin
    TokenType := ttUnknown;
    Token := ScannerLine[ScannerPos];
    Inc(ScannerPos);
  end;
end;

function GetVarValue(Name: String): Double;
var
  ValStr: String;
  fs: TFormatSettings;
begin
  fs.DecimalSeparator := '.';
  ValStr := Variables.Values[UpperCase(Name)];
  if ValStr = '' then Result := 0
  else Result := StrToFloatDef(ValStr, 0, fs);
end;

procedure SetVarValue(Name: String; Value: Double);
var
  fs: TFormatSettings;
begin
  fs.DecimalSeparator := '.';
  Variables.Values[UpperCase(Name)] := FloatToStr(Value, fs);
end;

function GetToken(const Input: String; var P: Integer): String;
begin
  while (P <= Length(Input)) and (Input[P] = ' ') do Inc(P);
  Result := '';
  if P <= Length(Input) then
  begin
    while (P <= Length(Input)) and (Input[P] <> ' ') do
    begin
      Result := Result + Input[P];
      Inc(P);
    end;
  end;
  Result := UpperCase(Result);
end;

procedure PushLoop(VarName: String; Limit, Step: Double; Target: PLine; Content: String);
begin
  if LoopStackTop >= 10 then RaiseError('Loop stack overflow', 0);
  Inc(LoopStackTop);
  LoopStack[LoopStackTop].VarName := VarName;
  LoopStack[LoopStackTop].Limit := Limit;
  LoopStack[LoopStackTop].Step := Step;
  LoopStack[LoopStackTop].TargetLine := Target;
  LoopStack[LoopStackTop].TargetContent := Content;
end;

procedure PopLoop;
begin
  if LoopStackTop > 0 then Dec(LoopStackTop);
end;

procedure AddLine(LineNum: Integer; Content: String);
var
  Current, Prev, NewLine: PLine;
begin
  Content := Trim(Content);
  if Content = '' then
  begin
    Current := ProgramHead;
    Prev := nil;
    while (Current <> nil) and (Current^.LineNum < LineNum) do
    begin
      Prev := Current;
      Current := Current^.Next;
    end;
    if (Current <> nil) and (Current^.LineNum = LineNum) then
    begin
      if Prev = nil then ProgramHead := Current^.Next
      else Prev^.Next := Current^.Next;
      Dispose(Current);
    end;
    Exit;
  end;
  New(NewLine);
  NewLine^.LineNum := LineNum;
  NewLine^.Content := Content;
  NewLine^.Next := nil;
  if (ProgramHead = nil) or (ProgramHead^.LineNum > LineNum) then
  begin
    NewLine^.Next := ProgramHead;
    ProgramHead := NewLine;
  end
  else
  begin
    Current := ProgramHead;
    Prev := nil;
    while (Current <> nil) and (Current^.LineNum < LineNum) do
    begin
      Prev := Current;
      Current := Current^.Next;
    end;
    if (Current <> nil) and (Current^.LineNum = LineNum) then
    begin
      Current^.Content := Content;
      Dispose(NewLine);
    end
    else
    begin
      if Prev <> nil then Prev^.Next := NewLine;
      NewLine^.Next := Current;
    end;
  end;
end;

procedure ListProgram;
var Current: PLine;
begin
  Current := ProgramHead;
  while Current <> nil do
  begin
    Writeln(Current^.LineNum, ' ', Current^.Content);
    Current := Current^.Next;
  end;
end;

procedure ClearProgram;
var Current, Temp: PLine;
begin
  Current := ProgramHead;
  while Current <> nil do
  begin
    Temp := Current;
    Current := Current^.Next;
    Dispose(Temp);
  end;
  ProgramHead := nil;
  LoopStackTop := 0;
  Variables.Clear;
end;

procedure SaveProgram(FileName: String);
var
  F: TextFile;
  Current: PLine;
begin
  AssignFile(F, FileName);
  try
    Rewrite(F);
    Current := ProgramHead;
    while Current <> nil do
    begin
      Writeln(F, Current^.LineNum, ' ', Current^.Content);
      Current := Current^.Next;
    end;
  finally
    CloseFile(F);
  end;
end;

procedure LoadProgram(FileName: String);
var
  F: TextFile;
  Line, LineNumStr: String;
  LineNum, P, Err: Integer;
begin
  if not FileExists(FileName) then RaiseError('File not found: ' + FileName, 0);
  ClearProgram;
  AssignFile(F, FileName);
  try
    Reset(F);
    while not EOF(F) do
    begin
      Readln(F, Line);
      Line := Trim(Line);
      if Line = '' then Continue;
      P := 1;
      while (P <= Length(Line)) and (Line[P] in ['0'..'9']) do Inc(P);
      if P > 1 then
      begin
        LineNumStr := Copy(Line, 1, P - 1);
        Val(LineNumStr, LineNum, Err);
        AddLine(LineNum, Copy(Line, P, Length(Line)));
      end;
    end;
  finally
    CloseFile(F);
  end;
end;

function ParseSimpleExpression: Double; forward;

function ParseFactor: Double;
var
  Err: Integer;
  fs: TFormatSettings;
  Arg: Double;
begin
  fs.DecimalSeparator := '.';
  if TokenType = ttNumber then
  begin
    Val(Token, Result, Err);
    if Err <> 0 then Result := StrToFloatDef(Token, 0, fs);
    NextToken;
  end
  else if TokenType = ttVariable then
  begin
    Result := GetVarValue(Token);
    NextToken;
  end
  else if (TokenType = ttKeyword) and (Token = 'SIN') then
  begin
    NextToken;
    if Token <> '(' then RaiseError('Expected ( after SIN', TokenStart);
    NextToken;
    Arg := ParseSimpleExpression;
    if Token <> ')' then RaiseError('Expected ) after SIN', TokenStart);
    NextToken;
    Result := Sin(Arg);
  end
  else if (TokenType = ttOperator) and (Token = '-') then
  begin
    NextToken;
    Result := -ParseFactor;
  end
  else if (TokenType = ttOperator) and (Token = '(') then
  begin
    NextToken;
    Result := ParseSimpleExpression;
    if Token <> ')' then RaiseError('Expected )', TokenStart);
    NextToken;
  end
  else if TokenType = ttEOF then
    RaiseError('Unexpected end of expression', TokenStart - 1)
  else
    RaiseError('Syntax Error: Unexpected token ' + Token, TokenStart);
end;

function ParseTerm: Double;
var
  Left, Divisor: Double;
  Op: String;
begin
  Left := ParseFactor;
  while (TokenType = ttOperator) and ((Token = '*') or (Token = '/')) do
  begin
    Op := Token;
    NextToken;
    if Op = '*' then Left := Left * ParseFactor
    else 
    begin
      Divisor := ParseFactor;
      if Divisor <> 0 then Left := Left / Divisor else 
        RaiseError('Division by Zero', TokenStart);
    end;
  end;
  Result := Left;
end;

function ParseSimpleExpression: Double;
var
  Left: Double;
  Op: String;
begin
  Left := ParseTerm;
  while (TokenType = ttOperator) and ((Token = '+') or (Token = '-')) do
  begin
    Op := Token;
    NextToken;
    if Op = '+' then Left := Left + ParseTerm
    else Left := Left - ParseTerm;
  end;
  Result := Left;
end;

function EvaluateFull: Double;
var
  Left, Right: Double;
  Op: String;
begin
  Result := ParseSimpleExpression;
  while (TokenType = ttOperator) and ((Token = '=') or (Token = '>') or (Token = '<') or (Token = '<>') or (Token = '<=') or (Token = '>=')) do
  begin
    Op := Token;
    Left := Result;
    NextToken;
    Right := ParseSimpleExpression;
    if Op = '=' then if Left = Right then Result := 1 else Result := 0
    else if Op = '>' then if Left > Right then Result := 1 else Result := 0
    else if Op = '<' then if Left < Right then Result := 1 else Result := 0
    else if Op = '<>' then if Left <> Right then Result := 1 else Result := 0
    else if Op = '<=' then if Left <= Right then Result := 1 else Result := 0
    else if Op = '>=' then if Left >= Right then Result := 1 else Result := 0;
  end;
end;

procedure ExecuteStatement(CmdLine: String);
var
  VarName, ForVar: String;
  StartVal, EndVal, StepVal, ValRes: Double;
  Target: PLine;
  Cmd: String;
  LastChar: Char;
begin
  ScannerLine := CmdLine;
  ScannerPos := 1;
  NextToken;
  
  while (TokenType <> ttEOF) do
  begin
    if (TokenType = ttKeyword) then
    begin
      Cmd := Token;
      if Cmd = 'PRINT' then
      begin
        NextToken;
        LastChar := #0;
        while (TokenType <> ttEOF) and not ((TokenType = ttOperator) and (Token = ':')) do
        begin
          if TokenType = ttString then
          begin
            Write(Token);
            NextToken;
            LastChar := ' ';
          end
          else
          begin
            Write(EvaluateFull);
            LastChar := ' ';
          end;

          if (TokenType = ttOperator) and ((Token = ',') or (Token = ';')) then
          begin
            LastChar := Token[1];
            NextToken;
            if (TokenType <> ttEOF) and not ((TokenType = ttOperator) and (Token = ':')) then
            begin
              if LastChar = ';' then Write('        ')
              else Write(' ');
            end;
          end
          else if (TokenType <> ttEOF) and not ((TokenType = ttOperator) and (Token = ':')) then
            RaiseError('Unexpected characters after PRINT item', TokenStart);
        end;
        if (LastChar <> ';') and (LastChar <> ',') then Writeln;
      end
      else if Cmd = 'LET' then
      begin
        NextToken;
        if TokenType <> ttVariable then RaiseError('Expected variable', TokenStart);
        VarName := Token;
        NextToken;
        if not ((TokenType = ttOperator) and (Token = '=')) then RaiseError('Expected =', TokenStart);
        NextToken;
        SetVarValue(VarName, EvaluateFull);
      end
      else if Cmd = 'GOTO' then
      begin
        NextToken;
        ValRes := EvaluateFull;
        Target := ProgramHead;
        while (Target <> nil) and (Target^.LineNum <> ValRes) do Target := Target^.Next;
        if Target <> nil then
        begin
          Jumped := True;
          NextLinePtr := Target;
          NextStatementContent := '';
          Exit;
        end
        else
          RaiseError('Line not found', TokenStart);
      end
      else if Cmd = 'IF' then
      begin
        NextToken;
        ValRes := EvaluateFull;
        if (TokenType = ttKeyword) and (Token = 'THEN') then
        begin
          NextToken;
          if ValRes <> 0 then
          begin
            ExecuteStatement(Copy(ScannerLine, TokenStart, Length(ScannerLine)));
            Exit;
          end
          else
          begin
            NextStatementContent := '';
            Exit;
          end;
        end
        else
          RaiseError('Expected THEN', TokenStart);
      end
      else if Cmd = 'FOR' then
      begin
        NextToken;
        if TokenType <> ttVariable then RaiseError('Expected variable', TokenStart);
        ForVar := Token;
        NextToken;
        if not ((TokenType = ttOperator) and (Token = '=')) then RaiseError('Expected =', TokenStart);
        NextToken;
        StartVal := EvaluateFull;
        if not ((TokenType = ttKeyword) and (Token = 'TO')) then RaiseError('Expected TO', TokenStart);
        NextToken;
        EndVal := EvaluateFull;
        StepVal := 1;
        if (TokenType = ttKeyword) and (Token = 'STEP') then
        begin
          NextToken;
          StepVal := EvaluateFull;
        end;
        SetVarValue(ForVar, StartVal);
        if CurrentExecutionLine <> nil then
        begin
          { Save current position for NEXT to jump back to }
          if (TokenType = ttOperator) and (Token = ':') then
            PushLoop(ForVar, EndVal, StepVal, CurrentExecutionLine, Copy(ScannerLine, ScannerPos, Length(ScannerLine)))
          else if (TokenType = ttEOF) then
            PushLoop(ForVar, EndVal, StepVal, CurrentExecutionLine^.Next, '')
          else
            PushLoop(ForVar, EndVal, StepVal, CurrentExecutionLine, Copy(ScannerLine, TokenStart, Length(ScannerLine)));
        end
        else
          RaiseError('FOR outside program', 0);
      end
      else if Cmd = 'NEXT' then
      begin
        if LoopStackTop = 0 then RaiseError('NEXT without FOR', TokenStart);
        NextToken;
        if TokenType = ttVariable then
        begin
          if Token <> LoopStack[LoopStackTop].VarName then
            RaiseError('Variable mismatch', TokenStart);
          NextToken;
        end;
        ForVar := LoopStack[LoopStackTop].VarName;
        SetVarValue(ForVar, GetVarValue(ForVar) + LoopStack[LoopStackTop].Step);
        if ((LoopStack[LoopStackTop].Step >= 0) and (GetVarValue(ForVar) <= LoopStack[LoopStackTop].Limit)) or 
           ((LoopStack[LoopStackTop].Step < 0) and (GetVarValue(ForVar) >= LoopStack[LoopStackTop].Limit)) then
        begin
          Jumped := True;
          NextLinePtr := LoopStack[LoopStackTop].TargetLine;
          NextStatementContent := LoopStack[LoopStackTop].TargetContent;
          Exit;
        end
        else
          PopLoop;
      end
      else if Cmd = 'REM' then
      begin
        Exit; { Skip rest of line }
      end
      else if (Cmd = 'LOAD') or (Cmd = 'SAVE') then
      begin
         { Handle LOAD/SAVE here or just allow them in multi-statement. }
         { Actually, they are already handled below in the original code. }
         if Cmd = 'SAVE' then
         begin
           NextToken;
           if TokenType <> ttString then RaiseError('Expected filename in quotes', TokenStart);
           SaveProgram(Token);
           NextToken;
         end
         else if Cmd = 'LOAD' then
         begin
           NextToken;
           if TokenType <> ttString then RaiseError('Expected filename in quotes', TokenStart);
           LoadProgram(Token);
           NextToken;
         end;
      end
      else if Cmd = 'SLEEP' then
      begin
        NextToken;
        ValRes := EvaluateFull;
        Sleep(Trunc(ValRes));
      end
      else if Cmd = 'CLS' then
      begin
        {$IFDEF MSWINDOWS}
        ExecuteProcess('cmd.exe', '/c cls');
        {$ELSE}
        Write(#27'[2J'#27'[H');
        {$ENDIF}
        NextToken;
      end
      else
        RaiseError('Unknown command: ' + Cmd, TokenStart);
    end
    else if (TokenType = ttVariable) then
    begin
      VarName := Token;
      NextToken;
      if (TokenType = ttOperator) and (Token = '=') then
      begin
        NextToken;
        SetVarValue(VarName, EvaluateFull);
      end
      else
        RaiseError('Unknown syntax: ' + Token, TokenStart);
    end
    else
      RaiseError('Unknown syntax: ' + Token, TokenStart);

    if (TokenType = ttEOF) then Break;

    if (TokenType = ttOperator) and (Token = ':') then
    begin
      NextToken;
    end
    else if (TokenType <> ttEOF) then
      RaiseError('Expected : or end of line, found ' + Token, TokenStart);
  end;
end;

procedure ProcessCommand(CmdLine: String);
var
  LineNumStr: String;
  LineNum, P, Err: Integer;
  CmdToken: String;
begin
  CmdLine := Trim(CmdLine);
  if CmdLine = '' then Exit;
  P := 1;
  while (P <= Length(CmdLine)) and (CmdLine[P] in ['0'..'9']) do Inc(P);
  if P > 1 then
  begin
    LineNumStr := Copy(CmdLine, 1, P - 1);
    Val(LineNumStr, LineNum, Err);
    AddLine(LineNum, Copy(CmdLine, P, Length(CmdLine)));
  end
  else
  begin
    P := 1;
    CmdToken := GetToken(CmdLine, P);
    if CmdToken = 'LIST' then 
    begin
      ListProgram;
    end
    else if CmdToken = 'RUN' then 
    begin
      CurrentExecutionLine := ProgramHead;
      Jumped := False;
      LoopStackTop := 0;
      Variables.Clear;
      NextStatementContent := '';
      
      while (CurrentExecutionLine <> nil) do
      begin
        try
          if NextStatementContent <> '' then
            ExecuteStatement(NextStatementContent)
          else
            ExecuteStatement(CurrentExecutionLine^.Content);
        except
          on E: EBasicError do
          begin
            Writeln('Error: ', E.Message);
            Writeln(IntToStr(CurrentExecutionLine^.LineNum), ' ', CurrentExecutionLine^.Content);
            if E.Col > 0 then
              Writeln(StringOfChar(' ', Length(IntToStr(CurrentExecutionLine^.LineNum)) + 1 + E.Col - 1) + '^');
            CurrentExecutionLine := nil;
            Break;
          end;
          on E: Exception do begin Writeln('Error: ', E.Message); CurrentExecutionLine := nil; Break; end;
        end;
        
        if Jumped then 
        begin 
          CurrentExecutionLine := NextLinePtr; 
          { NextStatementContent is already set by NEXT or GOTO }
          Jumped := False; 
        end
        else 
        begin
          CurrentExecutionLine := CurrentExecutionLine^.Next;
          NextStatementContent := '';
        end;
      end;
    end
    else if CmdToken = 'NEW' then 
    begin
      ClearProgram;
    end
    else if (CmdToken = 'BYE') or (CmdToken = 'EXIT') then Running := False
    else
    begin
      try
        ExecuteStatement(CmdLine);
      except
        on E: EBasicError do
        begin
          Writeln('Error: ', E.Message);
          Writeln(CmdLine);
          if E.Col > 0 then Writeln(StringOfChar(' ', E.Col - 1) + '^');
        end;
        on E: Exception do Writeln('Error: ', E.Message);
      end;
    end;
  end;
end;

var
  InputBuffer: String;
begin
  Variables := TStringList.Create;
  
  ProgramHead := nil;
  Running := True;
  Writeln('Tiny BASIC Interpreter');
  Writeln('Commands: LIST, RUN, NEW, BYE');
  while Running and not EOF do
  begin
    if EOF then Break;
    ReadLn(InputBuffer);
    ProcessCommand(InputBuffer);
  end;
  ClearProgram;
  Variables.Free;
end.
