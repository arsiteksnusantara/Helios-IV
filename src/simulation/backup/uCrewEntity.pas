unit uCrewEntity;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes,
  uModuleEntity;

type
  PCrewStateRec = ^TCrewStateRec;

  { TCrewEntity
    Represents an individual orbital station crew member.
    Embeds TCrewStateRec directly for O(1) zero-allocation snapshot export
    and handles stamina, metabolic rates, transit interpolation, and task efficiency. }
  TCrewEntity = class
  private
    FState: TCrewStateRec;

    // Non-persisted transit & visual slot state
    FInTransit: Boolean;
    FNextHopModuleUID: Integer;
    FTransitElapsedSec: Double;
    FTransitDurationSec: Double;
    FTransitStartPos: TVec2f;
    FTransitEndPos: TVec2f;

    function GetStatePtr: PCrewStateRec; inline;
    function GetCrewID: Integer; inline;
    function GetCurrentModuleUID: Integer; inline;
    function GetTargetModuleUID: Integer; inline;
    function GetTaskType: TCrewTaskType; inline;
    function GetStaminaPct: Double; inline;
    function GetIsEVA: Boolean; inline;
    function GetIsSheltered: Boolean; inline;
  public
    constructor Create(
      ACrewID: Integer;
      const AName, ASpecialty: string;
      AStartModuleUID: Integer;
      const AStartPos: TVec2f
    );

    // Hydrates entity from a persisted TCrewStateRec.
    procedure LoadFromState(const ASrc: TCrewStateRec; const ACurrentPos: TVec2f);

    // Copies flat POD state record into snapshot slot in one assignment.
    procedure ExportState(out ADest: TCrewStateRec); inline;

    // Task assignment commands (executed via simulation thread).
    procedure AssignIdle;
    procedure AssignRest(AHabModuleUID: Integer);
    procedure AssignRepair(ATargetModuleUID: Integer; AIsEVA: Boolean);
    procedure AssignResearch(ALabModuleUID: Integer);
    procedure AssignShelter(AShelterModuleUID: Integer);
    procedure CancelTask;

    // Inter-module movement & schematic visual interpolation.
    procedure BeginTransitHop(
      ANextModuleUID: Integer;
      const AFromPos, AToPos: TVec2f;
      ADurationSec: Double = 6.0
    );
    function UpdateTransit(ADtSec: Double): Boolean;
    procedure SnapVisualToModule(const AModCenter: TVec2f; ASlotIndex: Integer = 0);

    // Metabolic & work efficiency queries (zero-allocation per-tick math).
    function IsWorkingHeavy: Boolean; inline;
    function IsFatigued(const ABalancing: TBalancingConfig): Boolean; inline;
    function NeedsRest(const ABalancing: TBalancingConfig): Boolean; inline;
    function CanPerformEVA(ASolarStormActive: Boolean; const ABalancing: TBalancingConfig): Boolean; inline;
    function GetWorkSpeedMultiplier(
      ACurrentMod: TModuleEntity;
      const ABalancing: TBalancingConfig
    ): Double;

    function CalcO2ConsumptionKg(ADtSec: Double; const ABalancing: TBalancingConfig): Double; inline;
    function CalcCO2ProductionKg(ADtSec: Double; const ABalancing: TBalancingConfig): Double; inline;
    function CalcWaterConsumptionL(ADtSec: Double; const ABalancing: TBalancingConfig): Double; inline;
    function CalcMetabolicHeatKwt(const ABalancing: TBalancingConfig): Double; inline;

    // Updates stamina based on active task, cabin environment, and radiation exposure.
    procedure UpdateStamina(
      ADtSec: Double;
      ACurrentMod: TModuleEntity;
      ASolarStormActive: Boolean;
      const ABalancing: TBalancingConfig
    );

    // Applies instantaneous trauma (e.g., space debris impact injury).
    procedure ApplyInjury(AStaminaLossPct: Double);

    // Clamps stamina and progress bounds safely.
    procedure ClampState; inline;

    property State: TCrewStateRec read FState;
    property StatePtr: PCrewStateRec read GetStatePtr;
    property CrewID: Integer read GetCrewID;
    property CurrentModuleUID: Integer read GetCurrentModuleUID;
    property TargetModuleUID: Integer read GetTargetModuleUID;
    property TaskType: TCrewTaskType read GetTaskType;
    property StaminaPct: Double read GetStaminaPct;
    property IsEVA: Boolean read GetIsEVA;
    property IsSheltered: Boolean read GetIsSheltered;
    property InTransit: Boolean read FInTransit;
    property NextHopModuleUID: Integer read FNextHopModuleUID;
  end;

implementation

const
  INV_SECONDS_PER_DAY        = 1.0 / SECONDS_PER_DAY;
  INV_SECONDS_PER_HOUR       = 1.0 / SECONDS_PER_HOUR;
  MIN_EVA_STAMINA_PCT        = 25.0;
  AUTO_REST_STAMINA_PCT      = 25.0;
  CO2_PENALTY_STAMINA_PCT_HR = 10.0;
  CO2_PENALTY_WORK_MULT      = 0.65;
  STORM_EXPOSED_DRAIN_PCT_HR = 18.0; // Blueprint 9.3A
  CREW_SLOT_OFFSET_X: array[0..3] of Single = (-16.0, 16.0, -16.0, 16.0);
  CREW_SLOT_OFFSET_Y: array[0..3] of Single = (-10.0, -10.0, 12.0, 12.0);

function ClampD(AVal, AMin, AMax: Double): Double; inline;
begin
  if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

{ TCrewEntity }

constructor TCrewEntity.Create(
  ACrewID: Integer;
  const AName, ASpecialty: string;
  AStartModuleUID: Integer;
  const AStartPos: TVec2f
);
begin
  inherited Create;
  FillChar(FState, SizeOf(FState), 0);

  FState.CrewID           := ACrewID;
  FState.CrewName         := ShortString(Copy(AName, 1, 32));
  FState.Specialty        := ShortString(Copy(ASpecialty, 1, 24));
  FState.CurrentModuleUID := AStartModuleUID;
  FState.TargetModuleUID  := 0;
  FState.StaminaPct       := 100.0;
  FState.TaskType         := ctIdle;
  FState.TaskProgressPct  := 0.0;
  FState.IsEVA            := False;
  FState.IsSheltered      := False;
  FState.VisualX          := AStartPos.X;
  FState.VisualY          := AStartPos.Y;

  FInTransit := False;
  FNextHopModuleUID := 0;
  FTransitElapsedSec := 0.0;
  FTransitDurationSec := 6.0;
  FTransitStartPos := AStartPos;
  FTransitEndPos := AStartPos;
end;

procedure TCrewEntity.LoadFromState(const ASrc: TCrewStateRec; const ACurrentPos: TVec2f);
begin
  FState := ASrc;
  FState.VisualX := ACurrentPos.X;
  FState.VisualY := ACurrentPos.Y;

  FInTransit := False;
  FNextHopModuleUID := 0;
  FTransitElapsedSec := 0.0;
  FTransitDurationSec := 6.0;
  FTransitStartPos := ACurrentPos;
  FTransitEndPos := ACurrentPos;
  ClampState;
end;

procedure TCrewEntity.ExportState(out ADest: TCrewStateRec);
begin
  ADest := FState;
end;

function TCrewEntity.GetStatePtr: PCrewStateRec;
begin
  Result := @FState;
end;

function TCrewEntity.GetCrewID: Integer;
begin
  Result := FState.CrewID;
end;

function TCrewEntity.GetCurrentModuleUID: Integer;
begin
  Result := FState.CurrentModuleUID;
end;

function TCrewEntity.GetTargetModuleUID: Integer;
begin
  Result := FState.TargetModuleUID;
end;

function TCrewEntity.GetTaskType: TCrewTaskType;
begin
  Result := FState.TaskType;
end;

function TCrewEntity.GetStaminaPct: Double;
begin
  Result := FState.StaminaPct;
end;

function TCrewEntity.GetIsEVA: Boolean;
begin
  Result := FState.IsEVA;
end;

function TCrewEntity.GetIsSheltered: Boolean;
begin
  Result := FState.IsSheltered;
end;

procedure TCrewEntity.AssignIdle;
begin
  FState.TaskType := ctIdle;
  FState.TargetModuleUID := 0;
  FState.TaskProgressPct := 0.0;
  FState.IsEVA := False;
  FState.IsSheltered := False;
end;

procedure TCrewEntity.AssignRest(AHabModuleUID: Integer);
begin
  FState.TaskType := ctRest;
  FState.TargetModuleUID := AHabModuleUID;
  FState.TaskProgressPct := 0.0;
  FState.IsEVA := False;
  FState.IsSheltered := False;
end;

procedure TCrewEntity.AssignRepair(ATargetModuleUID: Integer; AIsEVA: Boolean);
begin
  FState.TargetModuleUID := ATargetModuleUID;
  FState.TaskProgressPct := 0.0;
  FState.IsSheltered := False;

  if AIsEVA then
  begin
    FState.TaskType := ctRepairEVA;
    FState.IsEVA := True;
  end
  else
  begin
    FState.TaskType := ctRepairInternal;
    FState.IsEVA := False;
  end;
end;

procedure TCrewEntity.AssignResearch(ALabModuleUID: Integer);
begin
  FState.TaskType := ctResearch;
  FState.TargetModuleUID := ALabModuleUID;
  FState.TaskProgressPct := 0.0;
  FState.IsEVA := False;
  FState.IsSheltered := False;
end;

procedure TCrewEntity.AssignShelter(AShelterModuleUID: Integer);
begin
  FState.TaskType := ctShelter;
  FState.TargetModuleUID := AShelterModuleUID;
  FState.TaskProgressPct := 0.0;
  FState.IsEVA := False;
  FState.IsSheltered := (FState.CurrentModuleUID = AShelterModuleUID);
end;

procedure TCrewEntity.CancelTask;
begin
  AssignIdle;
end;

procedure TCrewEntity.BeginTransitHop(
  ANextModuleUID: Integer;
  const AFromPos, AToPos: TVec2f;
  ADurationSec: Double
);
begin
  FInTransit := True;
  FNextHopModuleUID := ANextModuleUID;
  FTransitElapsedSec := 0.0;
  if ADurationSec > 0.5 then
    FTransitDurationSec := ADurationSec
  else
    FTransitDurationSec := 0.5;
  FTransitStartPos := AFromPos;
  FTransitEndPos := AToPos;
  FState.VisualX := AFromPos.X;
  FState.VisualY := AFromPos.Y;
end;

function TCrewEntity.UpdateTransit(ADtSec: Double): Boolean;
var
  T: Single;
begin
  if not FInTransit then
    Exit(False);

  FTransitElapsedSec := FTransitElapsedSec + ADtSec;
  if FTransitElapsedSec >= FTransitDurationSec then
  begin
    FInTransit := False;
    FState.CurrentModuleUID := FNextHopModuleUID;
    FNextHopModuleUID := 0;
    FState.VisualX := FTransitEndPos.X;
    FState.VisualY := FTransitEndPos.Y;

    if (FState.TaskType = ctShelter) and (FState.CurrentModuleUID = FState.TargetModuleUID) then
      FState.IsSheltered := True;

    Exit(True);
  end;

  T := Single(FTransitElapsedSec / FTransitDurationSec);
  FState.VisualX := FTransitStartPos.X + (FTransitEndPos.X - FTransitStartPos.X) * T;
  FState.VisualY := FTransitStartPos.Y + (FTransitEndPos.Y - FTransitStartPos.Y) * T;
  Result := False;
end;

procedure TCrewEntity.SnapVisualToModule(const AModCenter: TVec2f; ASlotIndex: Integer);
var
  SlotIdx: Integer;
begin
  if FInTransit then
    Exit;

  SlotIdx := ASlotIndex and 3;
  FState.VisualX := AModCenter.X + CREW_SLOT_OFFSET_X[SlotIdx];
  FState.VisualY := AModCenter.Y + CREW_SLOT_OFFSET_Y[SlotIdx];
end;

function TCrewEntity.IsWorkingHeavy: Boolean;
begin
  Result := FState.TaskType in [ctRepairInternal, ctRepairEVA];
end;

function TCrewEntity.IsFatigued(const ABalancing: TBalancingConfig): Boolean;
begin
  Result := FState.StaminaPct < ABalancing.StaminaFatigueThreshold;
end;

function TCrewEntity.NeedsRest(const ABalancing: TBalancingConfig): Boolean;
begin
  Result := FState.StaminaPct <= Min(AUTO_REST_STAMINA_PCT, ABalancing.StaminaFatigueThreshold);
end;

function TCrewEntity.CanPerformEVA(
  ASolarStormActive: Boolean;
  const ABalancing: TBalancingConfig
): Boolean;
begin
  Result := (not ASolarStormActive) and
            (FState.StaminaPct >= MIN_EVA_STAMINA_PCT) and
            (FState.TaskType <> ctShelter);
end;

function TCrewEntity.GetWorkSpeedMultiplier(
  ACurrentMod: TModuleEntity;
  const ABalancing: TBalancingConfig
): Double;
begin
  Result := 1.0;

  // Blueprint 8.4: Below 40% stamina halves repair & research speed
  if FState.StaminaPct < ABalancing.StaminaFatigueThreshold then
    Result := Result * ABalancing.FatigueWorkSpeedMultiplier;

  if (ACurrentMod <> nil) and ACurrentMod.IsPressurized then
  begin
    // Blueprint 9.3C: Pressurized suit required below 60 kPa slows crew by 35%
    if ACurrentMod.State.PressureKpa < ABalancing.SuitRequiredPressureKpa then
      Result := Result * (1.0 - ABalancing.SuitWorkSpeedPenalty);

    // Blueprint 3: High CO2 (>= 3000 ppm) degrades cognitive & work performance
    if ACurrentMod.State.CO2Ppm >= ABalancing.CO2PenaltyPpm then
      Result := Result * CO2_PENALTY_WORK_MULT;
  end;

  if Result < 0.15 then
    Result := 0.15;
end;

function TCrewEntity.CalcO2ConsumptionKg(
  ADtSec: Double;
  const ABalancing: TBalancingConfig
): Double;
begin
  if IsWorkingHeavy then
    Result := ABalancing.O2ConsumeWorkKgDay * (ADtSec * INV_SECONDS_PER_DAY)
  else
    Result := ABalancing.O2ConsumeRestKgDay * (ADtSec * INV_SECONDS_PER_DAY);
end;

function TCrewEntity.CalcCO2ProductionKg(
  ADtSec: Double;
  const ABalancing: TBalancingConfig
): Double;
begin
  if IsWorkingHeavy then
    Result := ABalancing.CO2ProduceWorkKgDay * (ADtSec * INV_SECONDS_PER_DAY)
  else
    Result := ABalancing.CO2ProduceRestKgDay * (ADtSec * INV_SECONDS_PER_DAY);
end;

function TCrewEntity.CalcWaterConsumptionL(
  ADtSec: Double;
  const ABalancing: TBalancingConfig
): Double;
begin
  if IsWorkingHeavy then
    Result := ABalancing.WaterConsumeWorkLDay * (ADtSec * INV_SECONDS_PER_DAY)
  else
    Result := ABalancing.WaterConsumeRestLDay * (ADtSec * INV_SECONDS_PER_DAY);
end;

function TCrewEntity.CalcMetabolicHeatKwt(const ABalancing: TBalancingConfig): Double;
begin
  if IsWorkingHeavy then
    Result := ABalancing.MetabolicHeatWorkKwt
  else
    Result := ABalancing.MetabolicHeatRestKwt;
end;

procedure TCrewEntity.UpdateStamina(
  ADtSec: Double;
  ACurrentMod: TModuleEntity;
  ASolarStormActive: Boolean;
  const ABalancing: TBalancingConfig
);
var
  DeltaPerHr: Double;
  InHabOnline: Boolean;
  InRadiationShelter: Boolean;
begin
  InHabOnline := (ACurrentMod <> nil) and
                 (ACurrentMod.ModuleType = mtHab) and
                 ACurrentMod.EffectivePowerOnline;

  InRadiationShelter := (ACurrentMod <> nil) and ACurrentMod.HasRadiationShelter;
  FState.IsSheltered := InRadiationShelter and (FState.TaskType = ctShelter);

  // Base task stamina rate (%/hr)
  case FState.TaskType of
    ctRest:
      if InHabOnline then
        DeltaPerHr := ABalancing.StaminaRecoveryHabPctHr
      else
        DeltaPerHr := 6.0; // Slow makeshift rest outside powered HAB
    ctRepairInternal:
      DeltaPerHr := -ABalancing.StaminaDrainInternalWorkPctHr;
    ctRepairEVA:
      DeltaPerHr := -ABalancing.StaminaDrainEVAWorkPctHr;
    ctResearch:
      DeltaPerHr := -(ABalancing.StaminaDrainIdlePctHr * 2.5);
    ctShelter:
      if InRadiationShelter then
        DeltaPerHr := -1.0
      else
        DeltaPerHr := -ABalancing.StaminaDrainIdlePctHr;
  else
    // ctIdle recovers passively if stationed inside powered HAB
    if InHabOnline then
      DeltaPerHr := ABalancing.StaminaRecoveryHabPctHr * 0.5
    else
      DeltaPerHr := -ABalancing.StaminaDrainIdlePctHr;
  end;

  // Environmental hazards inside current cabin (Blueprint 8.4 & 9.3)
  if (ACurrentMod <> nil) and ACurrentMod.IsPressurized and (not FState.IsEVA) then
  begin
    if ACurrentMod.State.PressureKpa < ABalancing.HypoxiaWarningPressureKpa then
      DeltaPerHr := DeltaPerHr - ABalancing.HypoxiaStaminaDrainPctHr;

    if ACurrentMod.State.CO2Ppm >= ABalancing.CO2PenaltyPpm then
      DeltaPerHr := DeltaPerHr - CO2_PENALTY_STAMINA_PCT_HR;
  end;

  // Solar radiation storm exposure penalty outside CORE shelter
  if ASolarStormActive and (not InRadiationShelter) then
    DeltaPerHr := DeltaPerHr - STORM_EXPOSED_DRAIN_PCT_HR;

  FState.StaminaPct := ClampD(
    FState.StaminaPct + (DeltaPerHr * (ADtSec * INV_SECONDS_PER_HOUR)),
    0.0,
    100.0
  );
end;

procedure TCrewEntity.ApplyInjury(AStaminaLossPct: Double);
begin
  if AStaminaLossPct > 0.0 then
    FState.StaminaPct := ClampD(FState.StaminaPct - AStaminaLossPct, 0.0, 100.0);
end;

procedure TCrewEntity.ClampState;
begin
  FState.StaminaPct      := ClampD(FState.StaminaPct, 0.0, 100.0);
  FState.TaskProgressPct := ClampD(FState.TaskProgressPct, 0.0, 100.0);
end;

end.

