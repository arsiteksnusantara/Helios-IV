unit uStationModel;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes,
  uSimSnapshot,
  uModuleEntity,
  uCrewEntity;

type
  PBulkheadStateRec = ^TBulkheadStateRec;
  TModuleIndexList  = array[0..MAX_STATION_MODULES - 1] of Integer;

  { TStationModel
    Central graph coordinator for HELIOS-IV.
    Owns all installed modules, inter-module bulkheads, and crew entities in
    flat fixed-capacity arrays (zero per-tick heap allocations).
    Provides zero-allocation BFS pathfinding, pressurized zone grouping,
    topology integrity enforcement, and shared resource pool management. }
  TStationModel = class
  private
    FModules: array[0..MAX_STATION_MODULES - 1] of TModuleEntity;
    FModuleCount: Integer;

    FBulkheads: array[0..MAX_BULKHEADS - 1] of TBulkheadStateRec;
    FBulkheadCount: Integer;

    FCrew: array[0..MAX_CREW_MEMBERS - 1] of TCrewEntity;
    FCrewCount: Integer;

    FNextModuleUID: Integer;
    FNextBulkheadID: Integer;
    FNextCrewID: Integer;
    FTopologyVersion: Cardinal;

    function GetModule(AIndex: Integer): TModuleEntity; inline;
    function GetBulkheadPtr(AIndex: Integer): PBulkheadStateRec; inline;
    function GetCrew(AIndex: Integer): TCrewEntity; inline;
    function AreGridAdjacent(AX1, AY1, AX2, AY2: Integer): Boolean; inline;
    function IsValidPositive(AVal: Double): Boolean; inline;
    procedure IncrementTopologyVersion; inline;
  public
    constructor Create;
    destructor Destroy; override;

    // Releases all entities and resets internal counters.
    procedure Clear;

    // Builds the standard 3-module starter configuration (CORE, NODE, HAB + 2 Crew).
    procedure InitStarterStation(
      const ACatalog: TModuleCatalogArray;
      const ABalancing: TBalancingConfig
    );

    // Reconstructs runtime entities from a persisted TSimSnapshot with full validation.
    procedure LoadFromSnapshot(
      const ASnap: TSimSnapshot;
      const ACatalog: TModuleCatalogArray
    );

    // Exports modules, bulkheads, crew, and aggregated logistics to ASnap.
    procedure ExportToSnapshot(var ASnap: TSimSnapshot);

    // -------------------------------------------------------------------------
    // Module Management & Lookup
    // -------------------------------------------------------------------------
    function CountModulesOfType(AModuleType: TModuleType): Integer;
    function CanPlaceModuleAt(AGridX, AGridY: Integer): Boolean;
    function CanInstallModule(
      AModuleType: TModuleType;
      AGridX, AGridY: Integer;
      const ACatalog: TModuleCatalogArray
    ): Boolean;
    function AddModule(
      AModuleType: TModuleType;
      AGridX, AGridY: Integer;
      const ACatalog: TModuleCatalogArray;
      const ABalancing: TBalancingConfig
    ): TModuleEntity;
    function FindModuleIndexByUID(AUID: Integer): Integer;
    function FindModuleByUID(AUID: Integer): TModuleEntity;
    function FindModuleByType(AModuleType: TModuleType): TModuleEntity;
    function FindModuleAtGrid(AGridX, AGridY: Integer): TModuleEntity;
    function HasModuleOfType(AModuleType: TModuleType; ARequireOnline: Boolean = False): Boolean;
    function FindRadiationShelterUID: Integer;
    function FindPrimaryHabUID: Integer;

    // -------------------------------------------------------------------------
    // Bulkhead & Airlock Management
    // -------------------------------------------------------------------------
    function AddBulkhead(AModAUID, AModBUID: Integer; AIsOpen: Boolean = True): Integer;
    function FindBulkheadIndexByID(ABulkheadID: Integer): Integer;
    function FindBulkheadIndexBetween(AModAUID, AModBUID: Integer): Integer;
    function SetBulkheadOpen(ABulkheadID: Integer; AIsOpen: Boolean): Boolean;
    function SetModuleBulkheadsOpen(AModuleUID: Integer; AIsOpen: Boolean): Integer;
    function HasOpenBulkheadForModule(AModuleUID: Integer): Boolean;

    // -------------------------------------------------------------------------
    // Zero-Allocation Graph Queries (Stack-Allocated BFS)
    // -------------------------------------------------------------------------
    function FindNextHopModuleUID(
      AFromUID, AToUID: Integer;
      ARequireOpenBulkheads: Boolean = True
    ): Integer;
    function AreModulesConnected(
      AModAUID, AModBUID: Integer;
      ARequireOpenBulkheads: Boolean = True
    ): Boolean;
    procedure GetPressurizedGroup(
      AStartModuleIdx: Integer;
      out AGroupIndices: TModuleIndexList;
      out AGroupCount: Integer
    );

    // -------------------------------------------------------------------------
    // Crew Roster & Spatial Helpers
    // -------------------------------------------------------------------------
    function AddCrew(const AName, ASpecialty: string; AStartModuleUID: Integer): TCrewEntity;
    function FindCrewByID(ACrewID: Integer): TCrewEntity;
    function CountCrewInModule(AModuleUID: Integer): Integer;
    function FindBestCrewForRepair(
      ATargetModuleUID: Integer;
      AIsEVA: Boolean;
      ASolarStormActive: Boolean;
      const ABalancing: TBalancingConfig
    ): TCrewEntity;
    function FindBestCrewForResearch(ALabModuleUID: Integer): TCrewEntity;
    procedure UpdateCrewVisualSlots;

    // -------------------------------------------------------------------------
    // Station-Wide Physical Aggregates & Shared Resource Pool
    // -------------------------------------------------------------------------
    function GetTotalMassTon: Double;
    function GetTotalDragAreaM2: Double;
    function GetTotalO2Kg: Double;
    function GetTotalWaterL: Double;
    function GetTotalHydrazineKg: Double;
    function GetTotalSparePartsKg: Double;
    function GetTotalO2CapacityKg: Double;
    function GetTotalWaterCapacityL: Double;
    function GetTotalHydrazineCapacityKg: Double;
    function GetTotalSparePartsCapacityKg: Double;

    function DistributeO2(AAmountKg: Double): Double;
    function ConsumeStationO2(AAmountKg: Double): Double;
    function DistributeWater(AAmountL: Double): Double;
    function ConsumeStationWater(AAmountL: Double): Double;
    function DistributeHydrazine(AAmountKg: Double): Double;
    function ConsumeStationHydrazine(AAmountKg: Double): Double;
    function DistributeSpareParts(AAmountKg: Double): Double;
    function ConsumeStationSpareParts(AAmountKg: Double): Double;
    procedure ApplyCargoManifest(const AManifest: TCargoManifest);

    // -------------------------------------------------------------------------
    // Properties
    // -------------------------------------------------------------------------
    property ModuleCount: Integer read FModuleCount;
    property Modules[AIndex: Integer]: TModuleEntity read GetModule;
    property BulkheadCount: Integer read FBulkheadCount;
    property BulkheadPtr[AIndex: Integer]: PBulkheadStateRec read GetBulkheadPtr;
    property CrewCount: Integer read FCrewCount;
    property Crew[AIndex: Integer]: TCrewEntity read GetCrew;
    property TopologyVersion: Cardinal read FTopologyVersion;
  end;

implementation

{ TStationModel }

constructor TStationModel.Create;
begin
  inherited Create;
  FillChar(FModules, SizeOf(FModules), 0);
  FillChar(FBulkheads, SizeOf(FBulkheads), 0);
  FillChar(FCrew, SizeOf(FCrew), 0);
  FModuleCount := 0;
  FBulkheadCount := 0;
  FCrewCount := 0;
  FNextModuleUID := 1;
  FNextBulkheadID := 1;
  FNextCrewID := 1;
  FTopologyVersion := 1;
end;

destructor TStationModel.Destroy;
begin
  Clear;
  inherited Destroy;
end;

procedure TStationModel.Clear;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
  begin
    FModules[I].Free;
    FModules[I] := nil;
  end;
  FModuleCount := 0;

  FillChar(FBulkheads, SizeOf(FBulkheads), 0);
  FBulkheadCount := 0;

  for I := 0 to FCrewCount - 1 do
  begin
    FCrew[I].Free;
    FCrew[I] := nil;
  end;
  FCrewCount := 0;

  FNextModuleUID := 1;
  FNextBulkheadID := 1;
  FNextCrewID := 1;
  IncrementTopologyVersion;
end;

function TStationModel.GetModule(AIndex: Integer): TModuleEntity;
begin
  if (AIndex >= 0) and (AIndex < FModuleCount) then
    Result := FModules[AIndex]
  else
    Result := nil;
end;

function TStationModel.GetBulkheadPtr(AIndex: Integer): PBulkheadStateRec;
begin
  if (AIndex >= 0) and (AIndex < FBulkheadCount) then
    Result := @FBulkheads[AIndex]
  else
    Result := nil;
end;

function TStationModel.GetCrew(AIndex: Integer): TCrewEntity;
begin
  if (AIndex >= 0) and (AIndex < FCrewCount) then
    Result := FCrew[AIndex]
  else
    Result := nil;
end;

function TStationModel.AreGridAdjacent(AX1, AY1, AX2, AY2: Integer): Boolean;
begin
  Result := (Abs(AX1 - AX2) + Abs(AY1 - AY2)) = 1;
end;

function TStationModel.IsValidPositive(AVal: Double): Boolean;
begin
  Result := (not IsNan(AVal)) and (not IsInfinite(AVal)) and (AVal > 0.0);
end;

procedure TStationModel.IncrementTopologyVersion;
begin
  Inc(FTopologyVersion);
  if FTopologyVersion = 0 then
    FTopologyVersion := 1;
end;

procedure TStationModel.InitStarterStation(
  const ACatalog: TModuleCatalogArray;
  const ABalancing: TBalancingConfig
);
var
  ModCore, ModHab: TModuleEntity;
begin
  Clear;

  // Starter 3-module linear backbone: CORE (0,0) - NODE (1,0) - HAB (2,0)
  ModCore := AddModule(mtCore, 0, 0, ACatalog, ABalancing);
  AddModule(mtNode, 1, 0, ACatalog, ABalancing);
  ModHab := AddModule(mtHab, 2, 0, ACatalog, ABalancing);

  // Starter crew (2 astronauts)
  if ModCore <> nil then
    AddCrew('Cmdr. Elena Vance', 'Flight Operations', ModCore.UID);
  if ModHab <> nil then
    AddCrew('Eng. Marcus Chen', 'Systems & EVA', ModHab.UID);

  UpdateCrewVisualSlots;
  IncrementTopologyVersion;
end;

procedure TStationModel.LoadFromSnapshot(
  const ASnap: TSimSnapshot;
  const ACatalog: TModuleCatalogArray
);
var
  I, MaxUID, MaxBID, MaxCID, SafeModUID: Integer;
  ModEnt, ModA, ModB, StartMod: TModuleEntity;
  CrewEnt: TCrewEntity;
  CrewRec: TCrewStateRec;
  BHRec: TBulkheadStateRec;
  StartPos: TVec2f;
  DefaultBalancing: TBalancingConfig;
begin
  Clear;
  FillChar(DefaultBalancing, SizeOf(DefaultBalancing), 0);
  DefaultBalancing.CabinTempInitialC   := DEF_CABIN_TEMP_INIT_C;
  DefaultBalancing.PressureInitialKpa  := DEF_PRESSURE_INIT_KPA;
  DefaultBalancing.O2PartialInitialKpa := DEF_O2_PARTIAL_INIT_KPA;
  DefaultBalancing.CO2InitialPpm       := DEF_CO2_INIT_PPM;

  // 1. Load modules with enum, UID uniqueness, and grid uniqueness validation
  MaxUID := 0;
  for I := 0 to Min(ASnap.ModuleCount, MAX_STATION_MODULES) - 1 do
  begin
    if (Ord(ASnap.Modules[I].ModuleType) < Ord(Low(TModuleType))) or
       (Ord(ASnap.Modules[I].ModuleType) > Ord(High(TModuleType))) then
      Continue;

    if (ASnap.Modules[I].UID <= 0) or (FindModuleByUID(ASnap.Modules[I].UID) <> nil) then
      Continue;

    if FindModuleAtGrid(ASnap.Modules[I].GridX, ASnap.Modules[I].GridY) <> nil then
      Continue;

    ModEnt := TModuleEntity.Create(
      ASnap.Modules[I].UID,
      ACatalog[ASnap.Modules[I].ModuleType],
      ASnap.Modules[I].GridX,
      ASnap.Modules[I].GridY,
      DefaultBalancing
    );
    ModEnt.LoadFromState(ASnap.Modules[I], ACatalog[ASnap.Modules[I].ModuleType]);
    FModules[FModuleCount] := ModEnt;
    Inc(FModuleCount);

    if ModEnt.UID > MaxUID then
      MaxUID := ModEnt.UID;
  end;
  FNextModuleUID := MaxUID + 1;

  // 2. Load bulkheads with endpoint existence & pressurization interlock validation
  MaxBID := 0;
  for I := 0 to Min(ASnap.BulkheadCount, MAX_BULKHEADS) - 1 do
  begin
    BHRec := ASnap.Bulkheads[I];
    if (BHRec.BulkheadID <= 0) or (BHRec.ModuleAUID = BHRec.ModuleBUID) then
      Continue;

    ModA := FindModuleByUID(BHRec.ModuleAUID);
    ModB := FindModuleByUID(BHRec.ModuleBUID);
    if (ModA = nil) or (ModB = nil) then
      Continue;

    if FindBulkheadIndexBetween(BHRec.ModuleAUID, BHRec.ModuleBUID) >= 0 then
      Continue;

    // Enforce safety interlock: never allow open bulkhead into unpressurized truss
    if (not ModA.IsPressurized) or (not ModB.IsPressurized) then
      BHRec.IsOpen := False;

    if IsNan(BHRec.SealIntegrityPct) or IsInfinite(BHRec.SealIntegrityPct) then
      BHRec.SealIntegrityPct := 100.0
    else
      BHRec.SealIntegrityPct := EnsureRange(BHRec.SealIntegrityPct, 0.0, 100.0);

    FBulkheads[FBulkheadCount] := BHRec;
    if BHRec.BulkheadID > MaxBID then
      MaxBID := BHRec.BulkheadID;
    Inc(FBulkheadCount);
  end;
  FNextBulkheadID := MaxBID + 1;

  // 3. Load crew with guaranteed valid module placement
  SafeModUID := FindRadiationShelterUID;
  MaxCID := 0;
  for I := 0 to Min(ASnap.CrewCount, MAX_CREW_MEMBERS) - 1 do
  begin
    CrewRec := ASnap.Crew[I];
    StartMod := FindModuleByUID(CrewRec.CurrentModuleUID);
    if (StartMod = nil) and (SafeModUID > 0) then
    begin
      CrewRec.CurrentModuleUID := SafeModUID;
      StartMod := FindModuleByUID(SafeModUID);
    end;

    if (CrewRec.TargetModuleUID > 0) and (FindModuleByUID(CrewRec.TargetModuleUID) = nil) then
    begin
      CrewRec.TargetModuleUID := 0;
      CrewRec.TaskType := ctIdle;
    end;

    if StartMod <> nil then
      StartPos := StartMod.GetWorldCenter
    else
      StartPos := Vec2f(0.0, 0.0);

    if CrewRec.CrewID <= 0 then
      CrewRec.CrewID := MaxCID + 1;

    CrewEnt := TCrewEntity.Create(
      CrewRec.CrewID,
      string(CrewRec.CrewName),
      string(CrewRec.Specialty),
      CrewRec.CurrentModuleUID,
      StartPos
    );
    CrewEnt.LoadFromState(CrewRec, StartPos);
    FCrew[FCrewCount] := CrewEnt;
    Inc(FCrewCount);

    if CrewEnt.CrewID > MaxCID then
      MaxCID := CrewEnt.CrewID;
  end;
  FNextCrewID := MaxCID + 1;

  UpdateCrewVisualSlots;
  IncrementTopologyVersion;
end;

procedure TStationModel.ExportToSnapshot(var ASnap: TSimSnapshot);
var
  I: Integer;
  TotMass, TotDrag, TotO2, TotWat, TotHyd, TotSpare: Double;
begin
  ASnap.TopologyVersion := FTopologyVersion;

  TotMass  := 0.0;
  TotDrag  := 0.0;
  TotO2    := 0.0;
  TotWat   := 0.0;
  TotHyd   := 0.0;
  TotSpare := 0.0;

  ASnap.ModuleCount := FModuleCount;
  for I := 0 to FModuleCount - 1 do
  begin
    FModules[I].ExportState(ASnap.Modules[I]);
    TotMass  := TotMass  + FModules[I].GetCurrentMassTon;
    TotDrag  := TotDrag  + FModules[I].GetCurrentDragAreaM2;
    TotO2    := TotO2    + FModules[I].State.O2StoredKg;
    TotWat   := TotWat   + FModules[I].State.WaterStoredL;
    TotHyd   := TotHyd   + FModules[I].State.HydrazineStoredKg;
    TotSpare := TotSpare + FModules[I].State.SparePartsStoredKg;
  end;

  ASnap.TotalMassTon            := TotMass;
  ASnap.TotalDragAreaM2         := TotDrag;
  ASnap.TotalO2StoredKg         := TotO2;
  ASnap.TotalWaterStoredL       := TotWat;
  ASnap.TotalHydrazineStoredKg  := TotHyd;
  ASnap.TotalSparePartsStoredKg := TotSpare;

  ASnap.BulkheadCount := FBulkheadCount;
  if FBulkheadCount > 0 then
    Move(FBulkheads[0], ASnap.Bulkheads[0], SizeUInt(FBulkheadCount) * SizeOf(TBulkheadStateRec));

  ASnap.CrewCount := FCrewCount;
  for I := 0 to FCrewCount - 1 do
    FCrew[I].ExportState(ASnap.Crew[I]);
end;

function TStationModel.CountModulesOfType(AModuleType: TModuleType): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FModuleCount - 1 do
    if FModules[I].ModuleType = AModuleType then
      Inc(Result);
end;

function TStationModel.CanPlaceModuleAt(AGridX, AGridY: Integer): Boolean;
var
  I: Integer;
  HasNeighbor: Boolean;
begin
  if FModuleCount >= MAX_STATION_MODULES then
    Exit(False);

  if (Abs(AGridX) > LIMIT_GRID_COORD_ABS) or (Abs(AGridY) > LIMIT_GRID_COORD_ABS) then
    Exit(False);

  if FModuleCount = 0 then
    Exit(True);

  HasNeighbor := False;
  for I := 0 to FModuleCount - 1 do
  begin
    if (FModules[I].State.GridX = AGridX) and (FModules[I].State.GridY = AGridY) then
      Exit(False); // Cell already occupied

    if AreGridAdjacent(FModules[I].State.GridX, FModules[I].State.GridY, AGridX, AGridY) then
      HasNeighbor := True;
  end;

  Result := HasNeighbor;
end;

function TStationModel.CanInstallModule(
  AModuleType: TModuleType;
  AGridX, AGridY: Integer;
  const ACatalog: TModuleCatalogArray
): Boolean;
var
  MaxAllowed: Integer;
begin
  if not CanPlaceModuleAt(AGridX, AGridY) then
    Exit(False);

  MaxAllowed := ACatalog[AModuleType].MaxCount;
  if MaxAllowed <= 0 then
    MaxAllowed := 1;

  Result := CountModulesOfType(AModuleType) < MaxAllowed;
end;

function TStationModel.AddModule(
  AModuleType: TModuleType;
  AGridX, AGridY: Integer;
  const ACatalog: TModuleCatalogArray;
  const ABalancing: TBalancingConfig
): TModuleEntity;
var
  I, NewUID: Integer;
  ModEnt, Neighbor: TModuleEntity;
  DefaultOpen: Boolean;
begin
  Result := nil;
  if not CanInstallModule(AModuleType, AGridX, AGridY, ACatalog) then
    Exit;

  NewUID := FNextModuleUID;
  Inc(FNextModuleUID);

  ModEnt := TModuleEntity.Create(NewUID, ACatalog[AModuleType], AGridX, AGridY, ABalancing);
  FModules[FModuleCount] := ModEnt;
  Inc(FModuleCount);

  // Automatically create bulkhead links to all orthogonally adjacent modules
  for I := 0 to FModuleCount - 2 do
  begin
    Neighbor := FModules[I];
    if AreGridAdjacent(Neighbor.State.GridX, Neighbor.State.GridY, AGridX, AGridY) then
    begin
      // Keep bulkhead sealed if either side is an unpressurized external truss (e.g., SOLAR)
      DefaultOpen := ModEnt.IsPressurized and Neighbor.IsPressurized;
      AddBulkhead(Neighbor.UID, ModEnt.UID, DefaultOpen);
    end;
  end;

  IncrementTopologyVersion;
  Result := ModEnt;
end;

function TStationModel.FindModuleIndexByUID(AUID: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
    if FModules[I].UID = AUID then
      Exit(I);
  Result := -1;
end;

function TStationModel.FindModuleByUID(AUID: Integer): TModuleEntity;
var
  Idx: Integer;
begin
  Idx := FindModuleIndexByUID(AUID);
  if Idx >= 0 then
    Result := FModules[Idx]
  else
    Result := nil;
end;

function TStationModel.FindModuleByType(AModuleType: TModuleType): TModuleEntity;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
    if FModules[I].ModuleType = AModuleType then
      Exit(FModules[I]);
  Result := nil;
end;

function TStationModel.FindModuleAtGrid(AGridX, AGridY: Integer): TModuleEntity;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
    if (FModules[I].State.GridX = AGridX) and (FModules[I].State.GridY = AGridY) then
      Exit(FModules[I]);
  Result := nil;
end;

function TStationModel.HasModuleOfType(AModuleType: TModuleType; ARequireOnline: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
  begin
    if FModules[I].ModuleType = AModuleType then
    begin
      if (not ARequireOnline) or FModules[I].EffectivePowerOnline then
        Exit(True);
    end;
  end;
  Result := False;
end;

function TStationModel.FindRadiationShelterUID: Integer;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
    if FModules[I].HasRadiationShelter then
      Exit(FModules[I].UID);
  if FModuleCount > 0 then
    Result := FModules[0].UID
  else
    Result := 0;
end;

function TStationModel.FindPrimaryHabUID: Integer;
var
  I: Integer;
begin
  for I := 0 to FModuleCount - 1 do
    if FModules[I].ModuleType = mtHab then
      Exit(FModules[I].UID);
  Result := FindRadiationShelterUID;
end;

function TStationModel.AddBulkhead(AModAUID, AModBUID: Integer; AIsOpen: Boolean): Integer;
var
  Idx: Integer;
  ModA, ModB: TModuleEntity;
begin
  if (AModAUID <= 0) or (AModBUID <= 0) or (AModAUID = AModBUID) or
     (FBulkheadCount >= MAX_BULKHEADS) then
    Exit(-1);

  if FindBulkheadIndexBetween(AModAUID, AModBUID) >= 0 then
    Exit(-1);

  ModA := FindModuleByUID(AModAUID);
  ModB := FindModuleByUID(AModBUID);
  if (ModA = nil) or (ModB = nil) then
    Exit(-1);

  // Safety interlock: force closed if either side is unpressurized
  if AIsOpen and ((not ModA.IsPressurized) or (not ModB.IsPressurized)) then
    AIsOpen := False;

  Idx := FBulkheadCount;
  FBulkheads[Idx].BulkheadID       := FNextBulkheadID;
  FBulkheads[Idx].ModuleAUID       := AModAUID;
  FBulkheads[Idx].ModuleBUID       := AModBUID;
  FBulkheads[Idx].IsOpen           := AIsOpen;
  FBulkheads[Idx].SealIntegrityPct := 100.0;

  Result := FNextBulkheadID;
  Inc(FNextBulkheadID);
  Inc(FBulkheadCount);
  IncrementTopologyVersion;
end;

function TStationModel.FindBulkheadIndexByID(ABulkheadID: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to FBulkheadCount - 1 do
    if FBulkheads[I].BulkheadID = ABulkheadID then
      Exit(I);
  Result := -1;
end;

function TStationModel.FindBulkheadIndexBetween(AModAUID, AModBUID: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to FBulkheadCount - 1 do
    if ((FBulkheads[I].ModuleAUID = AModAUID) and (FBulkheads[I].ModuleBUID = AModBUID)) or
       ((FBulkheads[I].ModuleAUID = AModBUID) and (FBulkheads[I].ModuleBUID = AModAUID)) then
      Exit(I);
  Result := -1;
end;

function TStationModel.SetBulkheadOpen(ABulkheadID: Integer; AIsOpen: Boolean): Boolean;
var
  Idx: Integer;
  ModA, ModB: TModuleEntity;
begin
  Idx := FindBulkheadIndexByID(ABulkheadID);
  if Idx < 0 then
    Exit(False);

  // Safety interlock: disallow opening bulkhead directly into unpressurized truss
  if AIsOpen then
  begin
    ModA := FindModuleByUID(FBulkheads[Idx].ModuleAUID);
    ModB := FindModuleByUID(FBulkheads[Idx].ModuleBUID);
    if (ModA = nil) or (ModB = nil) or (not ModA.IsPressurized) or (not ModB.IsPressurized) then
      Exit(False);
  end;

  if FBulkheads[Idx].IsOpen <> AIsOpen then
  begin
    FBulkheads[Idx].IsOpen := AIsOpen;
    IncrementTopologyVersion;
  end;
  Result := True;
end;

function TStationModel.SetModuleBulkheadsOpen(AModuleUID: Integer; AIsOpen: Boolean): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FBulkheadCount - 1 do
  begin
    if (FBulkheads[I].ModuleAUID = AModuleUID) or (FBulkheads[I].ModuleBUID = AModuleUID) then
    begin
      if SetBulkheadOpen(FBulkheads[I].BulkheadID, AIsOpen) then
        Inc(Result);
    end;
  end;
end;

function TStationModel.HasOpenBulkheadForModule(AModuleUID: Integer): Boolean;
var
  I: Integer;
begin
  for I := 0 to FBulkheadCount - 1 do
    if ((FBulkheads[I].ModuleAUID = AModuleUID) or (FBulkheads[I].ModuleBUID = AModuleUID)) and
       FBulkheads[I].IsOpen then
      Exit(True);
  Result := False;
end;

function TStationModel.FindNextHopModuleUID(
  AFromUID, AToUID: Integer;
  ARequireOpenBulkheads: Boolean
): Integer;
var
  StartIdx, GoalIdx, CurIdx, NextIdx, NeighborUID: Integer;
  Queue: array[0..MAX_STATION_MODULES - 1] of Integer;
  Parent: array[0..MAX_STATION_MODULES - 1] of Integer;
  Visited: array[0..MAX_STATION_MODULES - 1] of Boolean;
  Head, Tail, I, CurUID, TraceIdx: Integer;
begin
  if AFromUID = AToUID then
    Exit(AToUID);

  StartIdx := FindModuleIndexByUID(AFromUID);
  GoalIdx  := FindModuleIndexByUID(AToUID);
  if (StartIdx < 0) or (GoalIdx < 0) then
    Exit(0);

  FillChar(Visited, SizeOf(Visited), 0);
  for I := 0 to FModuleCount - 1 do
    Parent[I] := -1;

  Head := 0;
  Tail := 0;
  Queue[Tail] := StartIdx;
  Inc(Tail);
  Visited[StartIdx] := True;

  while Head < Tail do
  begin
    CurIdx := Queue[Head];
    Inc(Head);

    if CurIdx = GoalIdx then
      Break;

    CurUID := FModules[CurIdx].UID;
    for I := 0 to FBulkheadCount - 1 do
    begin
      if ARequireOpenBulkheads and (not FBulkheads[I].IsOpen) then
        Continue;

      if FBulkheads[I].ModuleAUID = CurUID then
        NeighborUID := FBulkheads[I].ModuleBUID
      else if FBulkheads[I].ModuleBUID = CurUID then
        NeighborUID := FBulkheads[I].ModuleAUID
      else
        Continue;

      NextIdx := FindModuleIndexByUID(NeighborUID);
      if (NextIdx >= 0) and (not Visited[NextIdx]) then
      begin
        Visited[NextIdx] := True;
        Parent[NextIdx] := CurIdx;
        Queue[Tail] := NextIdx;
        Inc(Tail);
      end;
    end;
  end;

  if not Visited[GoalIdx] then
    Exit(0);

  // Walk parent chain back from GoalIdx to the direct neighbor of StartIdx
  TraceIdx := GoalIdx;
  while (Parent[TraceIdx] >= 0) and (Parent[TraceIdx] <> StartIdx) do
    TraceIdx := Parent[TraceIdx];

  Result := FModules[TraceIdx].UID;
end;

function TStationModel.AreModulesConnected(
  AModAUID, AModBUID: Integer;
  ARequireOpenBulkheads: Boolean
): Boolean;
begin
  Result := FindNextHopModuleUID(AModAUID, AModBUID, ARequireOpenBulkheads) <> 0;
end;

procedure TStationModel.GetPressurizedGroup(
  AStartModuleIdx: Integer;
  out AGroupIndices: TModuleIndexList;
  out AGroupCount: Integer
);
var
  Visited: array[0..MAX_STATION_MODULES - 1] of Boolean;
  Head, CurIdx, NextIdx, CurUID, NeighborUID, I: Integer;
begin
  AGroupCount := 0;
  if (AStartModuleIdx < 0) or (AStartModuleIdx >= FModuleCount) then
    Exit;
  if not FModules[AStartModuleIdx].IsPressurized then
    Exit;

  FillChar(Visited, SizeOf(Visited), 0);
  Visited[AStartModuleIdx] := True;
  AGroupIndices[0] := AStartModuleIdx;
  AGroupCount := 1;
  Head := 0;

  while Head < AGroupCount do
  begin
    CurIdx := AGroupIndices[Head];
    Inc(Head);
    CurUID := FModules[CurIdx].UID;

    for I := 0 to FBulkheadCount - 1 do
    begin
      if not FBulkheads[I].IsOpen then
        Continue;

      if FBulkheads[I].ModuleAUID = CurUID then
        NeighborUID := FBulkheads[I].ModuleBUID
      else if FBulkheads[I].ModuleBUID = CurUID then
        NeighborUID := FBulkheads[I].ModuleAUID
      else
        Continue;

      NextIdx := FindModuleIndexByUID(NeighborUID);
      if (NextIdx >= 0) and (not Visited[NextIdx]) and FModules[NextIdx].IsPressurized then
      begin
        Visited[NextIdx] := True;
        AGroupIndices[AGroupCount] := NextIdx;
        Inc(AGroupCount);
      end;
    end;
  end;
end;

function TStationModel.AddCrew(
  const AName, ASpecialty: string;
  AStartModuleUID: Integer
): TCrewEntity;
var
  StartMod: TModuleEntity;
  StartPos: TVec2f;
  NewID: Integer;
begin
  Result := nil;
  if FCrewCount >= MAX_CREW_MEMBERS then
    Exit;

  StartMod := FindModuleByUID(AStartModuleUID);
  if (StartMod = nil) and (FModuleCount > 0) then
  begin
    StartMod := FModules[0];
    AStartModuleUID := StartMod.UID;
  end;

  if StartMod <> nil then
    StartPos := StartMod.GetWorldCenter
  else
    StartPos := Vec2f(0.0, 0.0);

  NewID := FNextCrewID;
  Inc(FNextCrewID);

  Result := TCrewEntity.Create(NewID, AName, ASpecialty, AStartModuleUID, StartPos);
  FCrew[FCrewCount] := Result;
  Inc(FCrewCount);
  UpdateCrewVisualSlots;
end;

function TStationModel.FindCrewByID(ACrewID: Integer): TCrewEntity;
var
  I: Integer;
begin
  for I := 0 to FCrewCount - 1 do
    if FCrew[I].CrewID = ACrewID then
      Exit(FCrew[I]);
  Result := nil;
end;

function TStationModel.CountCrewInModule(AModuleUID: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCrewCount - 1 do
    if (FCrew[I].CurrentModuleUID = AModuleUID) and (not FCrew[I].InTransit) then
      Inc(Result);
end;

function TStationModel.FindBestCrewForRepair(
  ATargetModuleUID: Integer;
  AIsEVA: Boolean;
  ASolarStormActive: Boolean;
  const ABalancing: TBalancingConfig
): TCrewEntity;
var
  I: Integer;
  BestScore, Score: Double;
  Cand: TCrewEntity;
begin
  Result := nil;
  BestScore := -1e9;

  for I := 0 to FCrewCount - 1 do
  begin
    Cand := FCrew[I];
    if Cand.TaskType = ctShelter then
      Continue;
    if AIsEVA and (not Cand.CanPerformEVA(ASolarStormActive, ABalancing)) then
      Continue;
    // Reuse crew already assigned to repair this exact module
    if (Cand.TaskType in [ctRepairInternal, ctRepairEVA]) and
       (Cand.TargetModuleUID = ATargetModuleUID) then
      Exit(Cand);

    Score := Cand.StaminaPct;
    if Cand.TaskType = ctIdle then
      Score := Score + 60.0
    else if Cand.TaskType = ctRest then
      Score := Score + 30.0
    else if Cand.TaskType = ctResearch then
      Score := Score + 10.0
    else
      Score := Score - 40.0;

    if Cand.CurrentModuleUID = ATargetModuleUID then
      Score := Score + 25.0;

    // For internal repair, ensure a reachable path exists through open bulkheads
    if (not AIsEVA) and (not AreModulesConnected(Cand.CurrentModuleUID, ATargetModuleUID, True)) then
      Continue;

    if Score > BestScore then
    begin
      BestScore := Score;
      Result := Cand;
    end;
  end;
end;

function TStationModel.FindBestCrewForResearch(ALabModuleUID: Integer): TCrewEntity;
var
  I: Integer;
  BestScore, Score: Double;
  Cand: TCrewEntity;
begin
  Result := nil;
  BestScore := -1e9;

  for I := 0 to FCrewCount - 1 do
  begin
    Cand := FCrew[I];
    if Cand.TaskType in [ctShelter, ctRepairInternal, ctRepairEVA] then
      Continue;
    if not AreModulesConnected(Cand.CurrentModuleUID, ALabModuleUID, True) then
      Continue;

    Score := Cand.StaminaPct;
    if Cand.TaskType = ctIdle then
      Score := Score + 50.0;
    if Cand.CurrentModuleUID = ALabModuleUID then
      Score := Score + 30.0;

    if Score > BestScore then
    begin
      BestScore := Score;
      Result := Cand;
    end;
  end;
end;

procedure TStationModel.UpdateCrewVisualSlots;
var
  SlotCounts: array[0..MAX_STATION_MODULES - 1] of Integer;
  I, ModIdx: Integer;
begin
  FillChar(SlotCounts, SizeOf(SlotCounts), 0);

  for I := 0 to FCrewCount - 1 do
  begin
    if FCrew[I].InTransit then
      Continue;

    ModIdx := FindModuleIndexByUID(FCrew[I].CurrentModuleUID);
    if ModIdx >= 0 then
    begin
      FCrew[I].SnapVisualToModule(FModules[ModIdx].GetWorldCenter, SlotCounts[ModIdx]);
      Inc(SlotCounts[ModIdx]);
    end;
  end;
end;

function TStationModel.GetTotalMassTon: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].GetCurrentMassTon;
end;

function TStationModel.GetTotalDragAreaM2: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].GetCurrentDragAreaM2;
end;

function TStationModel.GetTotalO2Kg: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].State.O2StoredKg;
end;

function TStationModel.GetTotalWaterL: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].State.WaterStoredL;
end;

function TStationModel.GetTotalHydrazineKg: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].State.HydrazineStoredKg;
end;

function TStationModel.GetTotalSparePartsKg: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].State.SparePartsStoredKg;
end;

function TStationModel.GetTotalO2CapacityKg: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].Spec.CapO2Kg;
end;

function TStationModel.GetTotalWaterCapacityL: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].Spec.CapWaterL;
end;

function TStationModel.GetTotalHydrazineCapacityKg: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].Spec.CapHydrazineKg;
end;

function TStationModel.GetTotalSparePartsCapacityKg: Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to FModuleCount - 1 do
    Result := Result + FModules[I].Spec.CapSparePartsKg;
end;

function TStationModel.DistributeO2(AAmountKg: Double): Double;
var
  I: Integer;
  Remaining, Added: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountKg) then
    Exit;

  Remaining := AAmountKg;
  for I := 0 to FModuleCount - 1 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Added := FModules[I].AddO2(Remaining);
    Result := Result + Added;
    Remaining := Remaining - Added;
  end;
end;

function TStationModel.ConsumeStationO2(AAmountKg: Double): Double;
var
  I: Integer;
  Remaining, Taken: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountKg) then
    Exit;

  Remaining := AAmountKg;
  // Drain expansion/storage tanks first (reverse order) to preserve CORE reserve
  for I := FModuleCount - 1 downto 0 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Taken := FModules[I].ConsumeO2(Remaining);
    Result := Result + Taken;
    Remaining := Remaining - Taken;
  end;
end;

function TStationModel.DistributeWater(AAmountL: Double): Double;
var
  I: Integer;
  Remaining, Added: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountL) then
    Exit;

  Remaining := AAmountL;
  for I := 0 to FModuleCount - 1 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Added := FModules[I].AddWater(Remaining);
    Result := Result + Added;
    Remaining := Remaining - Added;
  end;
end;

function TStationModel.ConsumeStationWater(AAmountL: Double): Double;
var
  I: Integer;
  Remaining, Taken: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountL) then
    Exit;

  Remaining := AAmountL;
  for I := FModuleCount - 1 downto 0 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Taken := FModules[I].ConsumeWater(Remaining);
    Result := Result + Taken;
    Remaining := Remaining - Taken;
  end;
end;

function TStationModel.DistributeHydrazine(AAmountKg: Double): Double;
var
  I: Integer;
  Remaining, Added: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountKg) then
    Exit;

  Remaining := AAmountKg;
  for I := 0 to FModuleCount - 1 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Added := FModules[I].AddHydrazine(Remaining);
    Result := Result + Added;
    Remaining := Remaining - Added;
  end;
end;

function TStationModel.ConsumeStationHydrazine(AAmountKg: Double): Double;
var
  I: Integer;
  Remaining, Taken: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountKg) then
    Exit;

  Remaining := AAmountKg;
  for I := FModuleCount - 1 downto 0 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Taken := FModules[I].ConsumeHydrazine(Remaining);
    Result := Result + Taken;
    Remaining := Remaining - Taken;
  end;
end;

function TStationModel.DistributeSpareParts(AAmountKg: Double): Double;
var
  I: Integer;
  Remaining, Added: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountKg) then
    Exit;

  Remaining := AAmountKg;
  for I := 0 to FModuleCount - 1 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Added := FModules[I].AddSpareParts(Remaining);
    Result := Result + Added;
    Remaining := Remaining - Added;
  end;
end;

function TStationModel.ConsumeStationSpareParts(AAmountKg: Double): Double;
var
  I: Integer;
  Remaining, Taken: Double;
begin
  Result := 0.0;
  if not IsValidPositive(AAmountKg) then
    Exit;

  Remaining := AAmountKg;
  for I := FModuleCount - 1 downto 0 do
  begin
    if Remaining <= 1e-9 then
      Break;
    Taken := FModules[I].ConsumeSpareParts(Remaining);
    Result := Result + Taken;
    Remaining := Remaining - Taken;
  end;
end;

procedure TStationModel.ApplyCargoManifest(const AManifest: TCargoManifest);
begin
  DistributeO2(AManifest.O2Kg);
  DistributeWater(AManifest.WaterL);
  DistributeHydrazine(AManifest.HydrazineKg);
  DistributeSpareParts(AManifest.SparePartsKg);
end;

end.
