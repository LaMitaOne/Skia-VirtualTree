unit uSkVirtualTree.Reg;

interface

procedure Register;

implementation

uses
  System.Classes,
  uSkVirtualTree;

procedure Register;
begin
  RegisterComponents('Skia', [TSkVirtualTree]);
end;

end.
