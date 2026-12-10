unit uSysOrbitalGNC;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes,
  uModuleEntity,
  uStationModel;

type
  { TOrbitalStepResult
    Zero-allocation per-tick telemetry summary returned by TSysOrbitalGNC.Step. }
  TOrbitalStepResult = record
    OrbitAngleDeg: Double;
    OrbitPhase: TOrbitPhase;
    PhaseRemainingSec: Double;
    AltitudeKm: Double;
    VelocityKms: Double;
    OrbitDecayRateMDay: Double;
    IsThrusterFiring: Boolean;
    PhaseJustChanged: Boolean;
    AltitudeWarning: Boolean;
    AltitudeCritical: Boolean;
    DeorbitTriggered: Boolean;
  end;

  { TSysOrbitalGNC
    Guidance, Navigation, and Control (GNC) orbital mechanics & propulsion solver.
    Tracks 90-minute sunlit/eclipse orbital cycles, atmospheric drag decay
    interpolated across altitude bands (420/380/320 km), thruster reboost burns,
    and debris-avoidance propulsion maneuvers with full NaN/bounds safety. }
  TSysOrbitalGNC = class
  private
    FOrbitAngleDeg: Double;
    FAltitudeKm: Double;
    FTargetAltitudeKm: Double;
    FIsBurningReboost: Boolean;
    FAvoidanceBurnRemSec: Double;
    FLastPhase: TOrbitPhase;
    FLastResult: TOrbitalStepResult;

    function GetIsThrusterFiring: Boolean; inline;
    function SafeClampD(AVal, AMin, AMax, ADefault: Double): Double; inline;
    function NormalizeAngleDeg(AAngleDeg: Double): Double; inline;
    function CalcDecayCoeffPerRatio(
      AAltitudeKm: Double;
      const ABalancing: TBalancingConfig
    ): Double;
    function CalcOrbitalVelocityKms(
      AAltitudeKm: Double;
      const ABalancing: TBalancingConfig
    ): Double; inline;
    function HasThrustersOnline(AStation: TStationModel): Boolean;
  public
    constructor Create;

    // Resets orbital state to a scenario's initial altitude and phase angle.
    procedure Reset(
      AInitialAltitudeKm: Double = DEF_NOMINAL_ALT_KM;
      AInitialAngleDeg: Double = 15.0
    );

    // Hydrates internal GNC state from a loaded mission snapshot (NaN-safe).
    procedure LoadState(AAltitudeKm, AOrbitAngleDeg: Double);

    // Fuel cost estimators for HUD previews and command validation.
    function EstimateReboostFuelKg(
      AStation: TStationModel;
      ATargetAltKm: Double;
      const ABalancing: TBalancingConfig
    ): Double;
    function EstimateDebrisAvoidanceFuelKg(
      AStation: TStationModel;
      const ABalancing: TBalancingConfig
    ): Double;

    // Initiates a controlled thruster burn toward ATargetAltKm.
    function StartReboost(
      AStation: TStationModel;
      ATargetAltKm: Double;
      const ABalancing: TBalancingConfig
    ): Boolean;

    // Executes an immediate high-thrust debris avoidance burn (0% collision risk).
    function ExecuteDebrisAvoidance(
      AStation: TStationModel;
      const ABalancing: TBalancingConfig;
      out AAltitudeBonusKm: Double
    ): Boolean;

    // Aborts any active reboost burn immediately.
    procedure AbortBurn; inline;

    // Executes one fixed-timestep orbital & propulsion tick (1 tick = ADtSec).
    procedure Step(
      AStation: TStationModel;
      ADtSec: Double;
      const ABalancing: TBalancingConfig;
      out AResult: TOrbitalStepResult
    );

    property OrbitAngleDeg: Double read FOrbitAngleDeg;
    property AltitudeKm: Double read FAltitudeKm;
    property TargetAltitudeKm: Double read FTargetAltitudeKm;
    property IsThrusterFiring: Boolean read GetIsThrusterFiring;
    property LastResult: TOrbitalStepResult read FLastResult;
  end;

implementation

const
  INV_SECONDS_PER_DAY     = 1.0 / SECONDS_PER_DAY;
  EARTH_RADIUS_KM         = 6371.0;
  MAX_OPERATIONAL_ALT     = 460.0;
  REBOOST_CLIMB_KM_SEC    = 0.04;  // Smooth altitude climb rate during active burn
  AVOIDANCE_BURN_VIS_S    = 12.0;  // Visual thruster plume duration for avoidance burn
  MIN_DECAY_COEFF         = 18.0;  // Floor above 450 km
  MIN_THRUSTER_INTEG_PCT  = 5.0;   // Thrusters inoperable if CORE integrity <= 5%

{ TSysOrbitalGNC }

constructor TSysOrbitalGNC.Create;
begin
  inherited Create;
  Reset(DEF_NOMINAL_ALT_KM, 15.0);
end;

function TSysOrbitalGNC.GetIsThrusterFiring: Boolean;
begin
  Result := FIsBurningReboost or (FAvoidanceBurnRemSec > 0.0);
end;

function TSysOrbitalGNC.SafeClampD(AVal, AMin, AMax, ADefault: Double): Double;
begin
  if IsNan(AVal) or IsInfinite(AVal) then
    Result := ADefault
  else if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

function TSysOrbitalGNC.NormalizeAngleDeg(AAngleDeg: Double): Double;
begin
  if IsNan(AAngleDeg) or IsInfinite(AAngleDeg) then
    Exit(0.0);
  Result := AAngleDeg - (360.0 * Floor(AAngleDeg / 360.0));
  if (Result < 0.0) or (Result >= 360.0) then
    Result := 0.0;
end;

procedure TSysOrbitalGNC.Reset(AInitialAltitudeKm, AInitialAngleDeg: Double);
var
  OrbitFrac, SunlitFrac: Double;
begin
  FAltitudeKm := SafeClampD(AInitialAltitudeKm, LIMIT_MIN_ALT_KM, MAX_OPERATIONAL_ALT, DEF_NOMINAL_ALT_KM);
  FTargetAltitudeKm := FAltitudeKm;
  FOrbitAngleDeg := NormalizeAngleDeg(AInitialAngleDeg);
  FIsBurningReboost := False;
  FAvoidanceBurnRemSec := 0.0;

  OrbitFrac := FOrbitAngleDeg / 360.0;
  SunlitFrac := DEF_SUNLIT_DURATION_SEC / DEF_ORBIT_DURATION_SEC;
  if OrbitFrac < SunlitFrac then
    FLastPhase := opSunlit
  else
    FLastPhase := opEclipse;

  FillChar(FLastResult, SizeOf(FLastResult), 0);
end;

procedure TSysOrbitalGNC.LoadState(AAltitudeKm, AOrbitAngleDeg: Double);
begin
  Reset(AAltitudeKm, AOrbitAngleDeg);
end;

function TSysOrbitalGNC.CalcDecayCoeffPerRatio(
  AAltitudeKm: Double;
  const ABalancing: TBalancingConfig
): Double;
var
  T: Double;
begin
  // Blueprint 8.5: Piecewise interpolation across 420 km, 380 km, and 320 km bands
  if AAltitudeKm >= ABalancing.NominalAltitudeKm then
  begin
    // Above 420 km: thinner upper thermosphere
    T := (AAltitudeKm - ABalancing.NominalAltitudeKm) / 40.0;
    Result := Max(MIN_DECAY_COEFF, ABalancing.DecayRate420Km * (1.0 - 0.35 * T));
  end
  else if AAltitudeKm >= ABalancing.SafeMinAltitudeKm then
  begin
    // 380..420 km band
    T := (ABalancing.NominalAltitudeKm - AAltitudeKm) /
         Max(1.0, ABalancing.NominalAltitudeKm - ABalancing.SafeMinAltitudeKm);
    Result := ABalancing.DecayRate420Km +
              (ABalancing.DecayRate380Km - ABalancing.DecayRate420Km) * T;
  end
  else if AAltitudeKm >= ABalancing.CriticalAltitudeKm then
  begin
    // 320..380 km band
    T := (ABalancing.SafeMinAltitudeKm - AAltitudeKm) /
         Max(1.0, ABalancing.SafeMinAltitudeKm - ABalancing.CriticalAltitudeKm);
    Result := ABalancing.DecayRate380Km +
              (ABalancing.DecayRate320Km - ABalancing.DecayRate380Km) * T;
  end
  else
  begin
    // Below 320 km: steep exponential atmospheric thickening toward deorbit
    T := (ABalancing.CriticalAltitudeKm - AAltitudeKm) / 25.0;
    Result := ABalancing.DecayRate320Km * Exp(Min(T, 3.0));
  end;
end;

function TSysOrbitalGNC.CalcOrbitalVelocityKms(
  AAltitudeKm: Double;
  const ABalancing: TBalancingConfig
): Double;
var
  RefR, CurR: Double;
begin
  // Keplerian scaling anchored at nominal 420 km -> 7.66 km/s
  RefR := EARTH_RADIUS_KM + ABalancing.NominalAltitudeKm;
  CurR := Max(EARTH_RADIUS_KM + 100.0, EARTH_RADIUS_KM + AAltitudeKm);
  Result := ABalancing.NominalVelocityKms * Sqrt(RefR / CurR);
end;

function TSysOrbitalGNC.HasThrustersOnline(AStation: TStationModel): Boolean;
var
  I: Integer;
begin
  if AStation = nil then
    Exit(False);

  for I := 0 to AStation.ModuleCount - 1 do
    if AStation.Modules[I].HasMainThrusters and
       AStation.Modules[I].EffectivePowerOnline and
       (AStation.Modules[I].State.IntegrityPct > MIN_THRUSTER_INTEG_PCT) then
      Exit(True);

  Result := False;
end;

function TSysOrbitalGNC.EstimateReboostFuelKg(
  AStation: TStationModel;
  ATargetAltKm: Double;
  const ABalancing: TBalancingConfig
): Double;
var
  ClampedTarget, DeltaKm, MassTon: Double;
begin
  if (AStation = nil) or IsNan(ATargetAltKm) or IsInfinite(ATargetAltKm) then
    Exit(0.0);

  ClampedTarget := SafeClampD(ATargetAltKm, LIMIT_MIN_ALT_KM, MAX_OPERATIONAL_ALT, FAltitudeKm);
  if ClampedTarget <= FAltitudeKm then
    Exit(0.0);

  DeltaKm := ClampedTarget - FAltitudeKm;
  MassTon := Max(1.0, AStation.GetTotalMassTon);
  Result := DeltaKm * MassTon * Max(0.0, ABalancing.ReboostHydrazinePerTonKm);
end;

function TSysOrbitalGNC.EstimateDebrisAvoidanceFuelKg(
  AStation: TStationModel;
  const ABalancing: TBalancingConfig
): Double;
begin
  if AStation = nil then
    Exit(0.0);

  Result := Max(1.0, AStation.GetTotalMassTon) * Max(0.0, ABalancing.DebrisAvoidHydrazinePerTon);
end;

function TSysOrbitalGNC.StartReboost(
  AStation: TStationModel;
  ATargetAltKm: Double;
  const ABalancing: TBalancingConfig
): Boolean;
var
  ClampedTarget, NeededFuel: Double;
begin
  Result := False;
  if (AStation = nil) or (not HasThrustersOnline(AStation)) or
     IsNan(ATargetAltKm) or IsInfinite(ATargetAltKm) then
    Exit;

  ClampedTarget := SafeClampD(ATargetAltKm, LIMIT_MIN_ALT_KM, MAX_OPERATIONAL_ALT, FAltitudeKm);
  if ClampedTarget <= (FAltitudeKm + 0.05) then
    Exit;

  NeededFuel := EstimateReboostFuelKg(AStation, ClampedTarget, ABalancing);
  if (NeededFuel <= 0.0) or (AStation.GetTotalHydrazineKg < 0.5) then
    Exit;

  FTargetAltitudeKm := ClampedTarget;
  FIsBurningReboost := True;
  Result := True;
end;

function TSysOrbitalGNC.ExecuteDebrisAvoidance(
  AStation: TStationModel;
  const ABalancing: TBalancingConfig;
  out AAltitudeBonusKm: Double
): Boolean;
var
  FuelReq, FuelTaken, BonusSpan: Double;
begin
  Result := False;
  AAltitudeBonusKm := 0.0;

  if (AStation = nil) or (not HasThrustersOnline(AStation)) then
    Exit;

  FuelReq := EstimateDebrisAvoidanceFuelKg(AStation, ABalancing);
  if (FuelReq <= 0.0) or (AStation.GetTotalHydrazineKg < FuelReq) then
    Exit;

  FuelTaken := AStation.ConsumeStationHydrazine(FuelReq);
  if FuelTaken < (FuelReq * 0.99) then
  begin
    // Refund partial draw if burn could not be committed
    if FuelTaken > 0.0 then
      AStation.DistributeHydrazine(FuelTaken);
    Exit;
  end;

  // Blueprint 9.3D: Avoidance burn yields +0.5 to +1.2 km altitude bonus
  BonusSpan := Max(0.0, ABalancing.DebrisAvoidAltBonusMaxKm - ABalancing.DebrisAvoidAltBonusMinKm);
  AAltitudeBonusKm := ABalancing.DebrisAvoidAltBonusMinKm + (Random * BonusSpan);
  FAltitudeKm := Min(MAX_OPERATIONAL_ALT, FAltitudeKm + AAltitudeBonusKm);

  if FTargetAltitudeKm < FAltitudeKm then
    FTargetAltitudeKm := FAltitudeKm;

  FAvoidanceBurnRemSec := AVOIDANCE_BURN_VIS_S;
  Result := True;
end;

procedure TSysOrbitalGNC.AbortBurn;
begin
  FIsBurningReboost := False;
  FTargetAltitudeKm := FAltitudeKm;
end;

procedure TSysOrbitalGNC.Step(
  AStation: TStationModel;
  ADtSec: Double;
  const ABalancing: TBalancingConfig;
  out AResult: TOrbitalStepResult
);
var
  OrbitDurSec, SunlitDurSec, SunlitFrac, OrbitFrac: Double;
  TotalMassTon, TotalDragM2, DragMassRatio: Double;
  DecayCoeff, DecayMDay, DecayKm: Double;
  ClimbKm, FuelNeeded, FuelUsed: Double;
  CurPhase: TOrbitPhase;
  ThrusterActive: Boolean;
begin
  FillChar(AResult, SizeOf(AResult), 0);
  if (AStation = nil) or IsNan(ADtSec) or IsInfinite(ADtSec) or (ADtSec <= 0.0) then
    Exit;

  // 1. Advance orbital angle and compute sunlit/eclipse phase
  OrbitDurSec  := Max(60.0, ABalancing.OrbitDurationMin * SECONDS_PER_MINUTE);
  SunlitDurSec := Max(10.0, ABalancing.SunlitDurationMin * SECONDS_PER_MINUTE);
  SunlitFrac   := SafeClampD(SunlitDurSec / OrbitDurSec, 0.05, 0.95, 0.611);

  FOrbitAngleDeg := NormalizeAngleDeg(FOrbitAngleDeg + (360.0 * (ADtSec / OrbitDurSec)));

  OrbitFrac := FOrbitAngleDeg / 360.0;
  if OrbitFrac < SunlitFrac then
  begin
    CurPhase := opSunlit;
    AResult.PhaseRemainingSec := (SunlitFrac - OrbitFrac) * OrbitDurSec;
  end
  else
  begin
    CurPhase := opEclipse;
    AResult.PhaseRemainingSec := (1.0 - OrbitFrac) * OrbitDurSec;
  end;

  AResult.PhaseJustChanged := (CurPhase <> FLastPhase);
  FLastPhase := CurPhase;

  // 2. Compute atmospheric drag orbital decay (Blueprint 8.5)
  TotalMassTon  := Max(1.0, AStation.GetTotalMassTon);
  TotalDragM2   := Max(0.0, AStation.GetTotalDragAreaM2);
  DragMassRatio := TotalDragM2 / TotalMassTon;

  DecayCoeff := CalcDecayCoeffPerRatio(FAltitudeKm, ABalancing);
  DecayMDay  := DecayCoeff * DragMassRatio;
  DecayKm    := (DecayMDay * 0.001) * (ADtSec * INV_SECONDS_PER_DAY);

  FAltitudeKm := Max(0.0, FAltitudeKm - DecayKm);

  // 3. Process active reboost thruster burn
  ThrusterActive := False;
  if FIsBurningReboost then
  begin
    if (not HasThrustersOnline(AStation)) or (FAltitudeKm >= FTargetAltitudeKm) then
      FIsBurningReboost := False
    else
    begin
      ClimbKm    := Min(REBOOST_CLIMB_KM_SEC * ADtSec, FTargetAltitudeKm - FAltitudeKm);
      FuelNeeded := ClimbKm * TotalMassTon * ABalancing.ReboostHydrazinePerTonKm;
      FuelUsed   := AStation.ConsumeStationHydrazine(FuelNeeded);

      if (FuelNeeded > 1e-9) and (FuelUsed > 1e-6) then
      begin
        FAltitudeKm := Min(MAX_OPERATIONAL_ALT, FAltitudeKm + ClimbKm * (FuelUsed / FuelNeeded));
        ThrusterActive := True;
        if (FuelUsed < (FuelNeeded * 0.99)) or (FAltitudeKm >= (FTargetAltitudeKm - 1e-4)) then
          FIsBurningReboost := False;
      end
      else
        FIsBurningReboost := False;
    end;
  end;

  // Track short visual plume duration for instantaneous avoidance maneuvers
  if FAvoidanceBurnRemSec > 0.0 then
  begin
    ThrusterActive := True;
    FAvoidanceBurnRemSec := Max(0.0, FAvoidanceBurnRemSec - ADtSec);
  end;

  // 4. Populate telemetry output and altitude alert flags
  AResult.OrbitAngleDeg      := FOrbitAngleDeg;
  AResult.OrbitPhase         := CurPhase;
  AResult.AltitudeKm         := FAltitudeKm;
  AResult.VelocityKms        := CalcOrbitalVelocityKms(FAltitudeKm, ABalancing);
  AResult.OrbitDecayRateMDay := DecayMDay;
  AResult.IsThrusterFiring   := ThrusterActive;
  AResult.AltitudeWarning    := (FAltitudeKm < ABalancing.SafeMinAltitudeKm);
  AResult.AltitudeCritical   := (FAltitudeKm <= ABalancing.CriticalAltitudeKm);
  AResult.DeorbitTriggered   := (FAltitudeKm <= ABalancing.CriticalDeorbitAltitudeKm);

  FLastResult := AResult;
end;

end.
