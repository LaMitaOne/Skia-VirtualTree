unit uSkiaVirtualTree.Reg;

interface

procedure Register;

implementation

uses
  System.Classes,
  uSkiaVirtualTree;

procedure Register;
begin
  RegisterComponents('Skia', [TSkiaVirtualTree]);
end;

end.
