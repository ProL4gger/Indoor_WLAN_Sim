clear; clc; close all;

%% 1. Load Floorplan, APs, and Customer Waypoints
load('mall_walls.mat', 'walls', 'aps', 'waypoints', 'mapWidth', 'mapHeight');
minWaypoints = 6;
assert(exist('waypoints', 'var') && size(waypoints, 1) >= minWaypoints, ...
    'Define at least %d waypoints in DiagramModder_2.m (Mode W) and save first!', minWaypoints);

%% 2. System Model Parameters (Auto-Derived from Student ID)
studentID = '34576';   % Change only this string to switch student IDs
digits    = studentID - '0';

maxAPs = max(digits);              % N = largest digit
n      = min(digits(digits > 0));  % Smallest non-zero digit
PAF    = digits(2);                % Second digit (dB per wall)
Pt     = digits(1)*10 + digits(2); % First two digits (dBm)
Gt     = digits(3);                % Third digit (dB)
Gr     = digits(4);                % Fourth digit (dB)

N = size(aps, 1);
assert(N == maxAPs, 'Expected %d APs for ID %s, but mall_walls.mat has %d.', maxAPs, studentID, N);

fc           = 2.4e9;
c            = 3e8;
lam          = c / fc;
minDistFloor = 0.1;    % Minimum distance safeguard (m)
shadowSigma  = 3.0;    % Shadowing noise std dev (dB)

%% 3. Build Offline Fingerprint Database (Needed for Bonus Handover)
X = 1.0;
[XGrid, YGrid] = meshgrid(0:X:mapWidth, 0:X:mapHeight);
[nRows, nCols] = size(XGrid);
PrGrid = zeros(nRows, nCols, N);

for k = 1:N
    apPos = aps(k, :);
    for r = 1:nRows
        for col = 1:nCols
            pt = [XGrid(r, col), YGrid(r, col)];
            d = max(norm(pt - apPos), minDistFloor);
            m = countWallIntersections(pt, apPos, walls);
            L = 10 * log10((4 * pi * d / lam)^n);
            PrGrid(r, col, k) = Pt + Gr + Gt - L - m * PAF;
        end
    end
end
trainLabels   = [XGrid(:), YGrid(:)];
trainFeatures = reshape(PrGrid, [], N);
[~, gridBestAP] = max(trainFeatures, [], 2);  % Best serving AP covering each grid point

%% 4. Sample Walking Trajectory at Strict Constant Speed (v = 1 m/s, dt = 0.5 s)
v  = 1.0;                 % Walking speed (m/s)
dt = 0.5;                 % Sampling interval (s)
ds = v * dt;              % Exact 0.5 m per sample

% Compute cumulative distance along the polyline of waypoints
segLengths = vecnorm(diff(waypoints, 1, 1), 2, 2);
keepIdx    = [true; segLengths > 1e-6];
cleanWp    = waypoints(keepIdx, :);
cumDist    = [0; cumsum(vecnorm(diff(cleanWp, 1, 1), 2, 2))];

% Resample at exact 0.5 m intervals from start (0 m) to total path length
sampleDist = (0:ds:cumDist(end))';
walkPos    = interp1(cumDist, cleanWp, sampleDist, 'linear');

numSteps = size(walkPos, 1);
timeVec  = (0:(numSteps - 1))' * dt;

%% 5. Compute Noisy Received Power Along Walk (Pr + shadowSigma*randn dB)
rng(7);  % Fixed seed for reproducible report figures (comment out for fresh random draws)
PrWalkTrue  = zeros(numSteps, N);
PrWalkNoisy = zeros(numSteps, N);

for t = 1:numSteps
    pt = walkPos(t, :);
    for k = 1:N
        d = max(norm(pt - aps(k, :)), minDistFloor);
        m = countWallIntersections(pt, aps(k, :), walls);
        L = 10 * log10((4 * pi * d / lam)^n);
        PrWalkTrue(t, k)  = Pt + Gr + Gt - L - m * PAF;
        PrWalkNoisy(t, k) = PrWalkTrue(t, k) + shadowSigma * randn();
    end
end

%% 6. Simulate Method 1 (H=0 dB), Method 2 (H=3, 6 dB), and Bonus (Fingerprinting)
H_values = [0, 3, 6];
servingH = zeros(numSteps, length(H_values));

for hIdx = 1:length(H_values)
    H = H_values(hIdx);
    [~, currAP] = max(PrWalkNoisy(1, :));
    servingH(1, hIdx) = currAP;
    for t = 2:numSteps
        [bestP, bestAP] = max(PrWalkNoisy(t, :));
        if bestAP ~= currAP && bestP > (PrWalkNoisy(t, currAP) + H)
            currAP = bestAP;
        end
        servingH(t, hIdx) = currAP;
    end
end

% Bonus: Fingerprinting-based serving AP selection
servingBonus = zeros(numSteps, 1);
estWalkPos   = zeros(numSteps, 2);
for t = 1:numSteps
    rmsDist = sqrt(sum((trainFeatures - PrWalkNoisy(t, :)).^2, 2));
    [~, bestIdx] = min(rmsDist);
    estWalkPos(t, :) = trainLabels(bestIdx, :);
    servingBonus(t)  = gridBestAP(bestIdx);
end

%% 7. Handover & Ping-Pong Metrics Table (Ping-Pong: return to previous AP within <= pingPongWindowSec)
pingPongWindowSec = 3.0;
hMethodNames = arrayfun(@(h) sprintf('Method %d (H = %g dB)', 1 + (h > 0), h), H_values, 'UniformOutput', false);
allMethods   = [hMethodNames, {'Bonus (Fingerprinting)'}];
allServing   = [servingH, servingBonus];

totalHO    = zeros(length(allMethods), 1);
pingPongHO = zeros(length(allMethods), 1);

for mIdx = 1:length(allMethods)
    seq = allServing(:, mIdx);
    hoIdx = find(diff(seq) ~= 0) + 1;   % Sample indices where AP changed
    totalHO(mIdx) = length(hoIdx);

    ppCount = 0;
    for j = 2:length(hoIdx)
        prevAP   = seq(hoIdx(j - 1) - 1);
        newAP    = seq(hoIdx(j));
        dtSwitch = timeVec(hoIdx(j)) - timeVec(hoIdx(j - 1));
        if newAP == prevAP && dtSwitch <= pingPongWindowSec
            ppCount = ppCount + 1;
        end
    end
    pingPongHO(mIdx) = ppCount;
end

ppColName = sprintf('PingPong_Handovers_Within_%gs', pingPongWindowSec);
resultsTable = table(allMethods', totalHO, pingPongHO, ...
    'VariableNames', {'Handover_Method', 'Total_Handovers', ppColName});
disp('=== Handover Performance Summary ===');
disp(resultsTable);

% Create single tabbed output window for all Part 3 plots
mainFig = figure('Name', sprintf('Walking Customer Handover Simulation (ID: %s)', studentID), ...
    'NumberTitle', 'off', 'Position', [60 60 1400 680]);
tg = uitabgroup(mainFig);

%% 8. Output Plot 1: Floorplan Walk Colored by Serving AP (Method 1 vs Method 2 H=3 dB vs Bonus)
apColors = lines(N);
idxH0 = find(H_values == 0, 1);
idxH3 = find(H_values == 3, 1);
plotConfigs = {servingH(:, idxH0), sprintf('Method 1: Strongest AP (H = %g dB)', H_values(idxH0)); ...
               servingH(:, idxH3), sprintf('Method 2: Hysteresis (H = %g dB)', H_values(idxH3)); ...
               servingBonus,       'Bonus: Fingerprinting-Based Serving AP'};

tab1 = uitab(tg, 'Title', 'Trajectory by Serving AP');
for p = 1:3
    subplot(1, 3, p, 'Parent', tab1); hold on; axis equal; grid on;
    xlim([0 mapWidth]); ylim([0 mapHeight]);
    plot([walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'k-', 'LineWidth', 1.2);

    seq = plotConfigs{p, 1};
    hLegend = gobjects(N, 1);
    for k = 1:N
        idxK = (seq == k);
        if any(idxK)
            hLegend(k) = plot(walkPos(idxK, 1), walkPos(idxK, 2), '.', 'Color', apColors(k, :), 'MarkerSize', 12);
        else
            hLegend(k) = plot(nan, nan, '.', 'Color', apColors(k, :), 'MarkerSize', 12);
        end
        plot(aps(k,1), aps(k,2), 's', 'MarkerSize', 9, 'MarkerFaceColor', apColors(k, :), 'MarkerEdgeColor', 'k');
        text(aps(k,1)+0.8, aps(k,2)+0.8, sprintf('AP%d', k), 'FontWeight', 'bold', 'FontSize', 8);
    end
    plot(walkPos(1,1), walkPos(1,2), 'go', 'MarkerSize', 9, 'MarkerFaceColor', 'g');
    plot(walkPos(end,1), walkPos(end,2), 'rx', 'MarkerSize', 10, 'LineWidth', 2);
    legend(hLegend, arrayfun(@(k) sprintf('AP%d', k), 1:N, 'UniformOutput', false), 'Location', 'best');
    title(plotConfigs{p, 2});
    xlabel('X (m)'); ylabel('Y (m)');
end

%% 9. Output Plot 2: Received Power vs. Time with Handover Instants Marked
tab2 = uitab(tg, 'Title', 'Received Power & Handovers');

subplot(2, 1, 1, 'Parent', tab2); hold on; grid on;
for k = 1:N
    plot(timeVec, PrWalkNoisy(:, k), 'Color', apColors(k, :), 'LineWidth', 1.3, ...
        'DisplayName', sprintf('AP %d', k));
end
hoM1 = find(diff(servingH(:, idxH0)) ~= 0) + 1;
for idx = hoM1'
    xline(timeVec(idx), 'k--', 'Alpha', 0.45, 'HandleVisibility', 'off');
end
plot(timeVec(hoM1), max(PrWalkNoisy(hoM1, :), [], 2), 'kv', 'MarkerFaceColor', 'y', ...
    'MarkerSize', 7, 'DisplayName', sprintf('Handover Instant (%d total)', length(hoM1)));
ylabel('Received Power (dBm)');
title(sprintf('Method 1 (H = %g dB): Noisy Received Power & Handover Instants', H_values(idxH0)));
legend('Location', 'eastoutside');

subplot(2, 1, 2, 'Parent', tab2); hold on; grid on;
for k = 1:N
    plot(timeVec, PrWalkNoisy(:, k), 'Color', apColors(k, :), 'LineWidth', 1.3, ...
        'DisplayName', sprintf('AP %d', k));
end
hoM2 = find(diff(servingH(:, idxH3)) ~= 0) + 1;
for idx = hoM2'
    xline(timeVec(idx), 'r--', 'Alpha', 0.65, 'HandleVisibility', 'off');
end
servingP_M2 = arrayfun(@(t) PrWalkNoisy(t, servingH(t, idxH3)), hoM2);
plot(timeVec(hoM2), servingP_M2, 'r^', 'MarkerFaceColor', 'r', ...
    'MarkerSize', 8, 'DisplayName', sprintf('Handover Instant (%d total)', length(hoM2)));
xlabel('Time (s)'); ylabel('Received Power (dBm)');
title(sprintf('Method 2 (H = %g dB Hysteresis): Noisy Received Power & Handover Instants', H_values(idxH3)));
legend('Location', 'eastoutside');

exportgraphics(tab1, 'figures/trajectory_serving_ap.png', 'Resolution', 300);
exportgraphics(tab2, 'figures/received_power_handovers.png', 'Resolution', 300);
%% --- Helper: Exact Segment-Segment Wall Intersection Counter (m) ---
function m = countWallIntersections(p1, p2, walls)
    x1 = p1(1); y1 = p1(2);
    x2 = p2(1); y2 = p2(2);
    x3 = walls(:, 1); y3 = walls(:, 2);
    x4 = walls(:, 3); y4 = walls(:, 4);

    denom = (x1 - x2) .* (y3 - y4) - (y1 - y2) .* (x3 - x4);
    valid = abs(denom) > 1e-12;

    t = zeros(size(denom));
    u = zeros(size(denom));
    t(valid) = ((x1 - x3(valid)) .* (y3(valid) - y4(valid)) - (y1 - y3(valid)) .* (x3(valid) - x4(valid))) ./ denom(valid);
    u(valid) = -((x1 - x2) .* (y1 - y3(valid)) - (y1 - y2) .* (x1 - x3(valid))) ./ denom(valid);

    m = sum(valid & (t >= 0) & (t <= 1) & (u >= 0) & (u <= 1));
end