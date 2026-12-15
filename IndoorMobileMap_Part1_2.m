clear; clc; close all;

%% 1. Load Saved Floorplan & AP Locations
load('mall_walls.mat', 'walls', 'aps', 'mapWidth', 'mapHeight');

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

fc           = 2.4e9;           % Carrier frequency: 2.4 GHz
c            = 3e8;             % Speed of light (m/s)
lam          = c / fc;          % Wavelength
minDistFloor = 0.1;             % Minimum distance safeguard (m)
shadowSigma  = 3.0;             % Shadowing noise std dev (dB)

%% 3. Offline Training Phase: Build Fingerprint Database on X-meter Grid
X = 1.0;                  % Grid spacing in meters (adjust if desired)
xVec = 0:X:mapWidth;
yVec = 0:X:mapHeight;
[XGrid, YGrid] = meshgrid(xVec, yVec);
[nRows, nCols] = size(XGrid);

% PrMap stores received power (dBm) for each AP across the 2D grid
PrMap = zeros(nRows, nCols, N);

fprintf('Computing fingerprint database (%d grid points x %d APs)...\n', nRows*nCols, N);
for k = 1:N
    apPos = aps(k, :);
    for r = 1:nRows
        for col = 1:nCols
            pt = [XGrid(r, col), YGrid(r, col)];
            d = max(norm(pt - apPos), minDistFloor); % Clamp d >= minDistFloor to avoid log(0)
            m = countWallIntersections(pt, apPos, walls);
            L = 10 * log10((4 * pi * d / lam)^n);
            PrMap(r, col, k) = Pt + Gr + Gt - L - m * PAF;
        end
    end
end

% Flatten into training dataset: Features = [AP1* ... APN*], Labels = [x, y]
trainLabels   = [XGrid(:), YGrid(:)];
trainFeatures = reshape(PrMap, [], N);
fprintf('\n=== Fingerprint Dataset Dimensions ===\n');
fprintf('Spatial Grid (Y x X):       %d x %d (%d reference points)\n', size(XGrid, 1), size(XGrid, 2), size(trainFeatures, 1));
fprintf('3D Power Map (PrMap):       %d x %d x %d (Rows x Cols x APs)\n', size(PrMap, 1), size(PrMap, 2), size(PrMap, 3));
fprintf('Training Features Matrix:   %d x %d (Samples x AP RSSI Features)\n', size(trainFeatures, 1), size(trainFeatures, 2));
fprintf('Training Labels Matrix:     %d x %d (Samples x [X, Y] Coordinates)\n', size(trainLabels, 1), size(trainLabels, 2));

% Create single tabbed output window for all Part 1 & 2 plots
mainFig = figure('Name', sprintf('Indoor RF Propagation & Static Localization (ID: %s)', studentID), ...
    'NumberTitle', 'off', 'Position', [60 60 1300 720]);
tg = uitabgroup(mainFig);

%% 3b. Output: Fingerprinting Training Grid Visualization (Matches PDF Page 3)
tab1 = uitab(tg, 'Title', 'Training Grid');
ax1  = axes('Parent', tab1);
hold(ax1, 'on'); axis(ax1, 'equal'); grid(ax1, 'on');
xlim(ax1, [0 mapWidth]); ylim(ax1, [0 mapHeight]);

% Plot all training grid points (X-meter spacing)
plot(ax1, XGrid(:), YGrid(:), '.', 'Color', [0.2 0.75 0.2], 'MarkerSize', 6);

% Overlay walls and AP markers
plot(ax1, [walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'b-', 'LineWidth', 1.8);
plot(ax1, aps(:,1), aps(:,2), 'ks', 'MarkerSize', 10, 'MarkerFaceColor', 'k');
for k = 1:N
    text(ax1, aps(k,1) + 0.8, aps(k,2) + 0.8, sprintf('AP%d', k), ...
        'FontWeight', 'bold', 'Color', 'k', 'BackgroundColor', 'w', 'Margin', 1);
end

xlabel(ax1, 'X (m)'); ylabel(ax1, 'Y (m)');
title(ax1, sprintf('Fingerprint Training Database Grid (X = %.1f m, %d Reference Points)', X, numel(XGrid)));

%% 4. Output 1: Contour Plots (Individual APs + All APs Combined)
tab2 = uitab(tg, 'Title', 'Received Power Contours');
nColsSub = ceil(sqrt(N + 1));
nRowsSub = ceil((N + 1) / nColsSub);
for k = 1:N
    subplot(nRowsSub, nColsSub, k, 'Parent', tab2);
    contourf(XGrid, YGrid, PrMap(:, :, k), 12, 'LineColor', 'none'); hold on;
    plot([walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'k-', 'LineWidth', 0.8);
    plot(aps(k,1), aps(k,2), 'rp', 'MarkerSize', 10, 'MarkerFaceColor', 'r');
    colorbar; axis equal tight;
    title(sprintf('AP %d (dBm)', k));
    xlabel('X (m)'); ylabel('Y (m)');
end

% Combined coverage contour (max received power across all APs at each point)
subplot(nRowsSub, nColsSub, (N + 1):(nRowsSub * nColsSub), 'Parent', tab2);
PrAll = max(PrMap, [], 3);
contourf(XGrid, YGrid, PrAll, 15, 'LineColor', 'k'); hold on;
plot([walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'w-', 'LineWidth', 1.1);
plot(aps(:,1), aps(:,2), 'rp', 'MarkerSize', 10, 'MarkerFaceColor', 'r');
colorbar; axis equal tight;
title('All APs Combined Coverage (dBm)');
xlabel('X (m)'); ylabel('Y (m)');

%% 5. Output 2: Static Customer Localization (1-NN Fingerprinting)
useManualInput = false;   % Set to true during live evaluation to type RSSI values

if useManualInput
    rxInput = input(sprintf('Enter received power vector [AP1 ... AP%d] in dBm: ', N));
    trueTestLoc = [];
else
    % Off-grid ground-truth coordinate (tests both grid quantization & shadowing noise)
    trueTestLoc = [round(0.5 * mapWidth) + 0.3, round(0.5 * mapHeight) + 0.4];
    rxInput = zeros(1, N);
    for k = 1:N
        d = max(norm(trueTestLoc - aps(k, :)), minDistFloor);
        m = countWallIntersections(trueTestLoc, aps(k, :), walls);
        L = 10 * log10((4 * pi * d / lam)^n);
        rxInput(k) = Pt + Gr + Gt - L - m * PAF + shadowSigma * randn();
    end
end

% Compute RMS / Euclidean distance in N-dimensional signal space
rmsDistances = sqrt(sum((trainFeatures - rxInput).^2, 2));
[minDist, bestIdx] = min(rmsDistances);
estLoc = trainLabels(bestIdx, :);

% Print results and localization error (if ground truth is known)
fprintf('\nInput RSSI (dBm):    [%s]\n', num2str(rxInput, '%.2f '));
fprintf('Estimated Location:  (%.1f m, %.1f m) | RMS Signal Distance: %.2f dB\n', ...
    estLoc(1), estLoc(2), minDist);

if ~isempty(trueTestLoc)
    locError = norm(estLoc - trueTestLoc);
    fprintf('True Location:       (%.1f m, %.1f m)\n', trueTestLoc(1), trueTestLoc(2));
    fprintf('Localization Error:  %.2f m\n', locError);
end

% Plot Floorplan, True Position (o), and Estimated Position (*)
tab3 = uitab(tg, 'Title', '1-NN Localization');
ax3  = axes('Parent', tab3);
hold(ax3, 'on'); axis(ax3, 'equal'); grid(ax3, 'on');
xlim(ax3, [0 mapWidth]); ylim(ax3, [0 mapHeight]);
plot(ax3, [walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'b-', 'LineWidth', 1.8);

hAP = plot(ax3, aps(:,1), aps(:,2), 'ks', 'MarkerSize', 9, 'MarkerFaceColor', [0.1 0.85 0.2]);
for k = 1:N
    text(ax3, aps(k,1)+0.8, aps(k,2)+0.8, sprintf('AP%d', k), 'FontWeight', 'bold', 'Color', [0 0.5 0]);
end

hEst = plot(ax3, estLoc(1), estLoc(2), 'r*', 'MarkerSize', 14, 'LineWidth', 2);

if ~isempty(trueTestLoc)
    hTrue = plot(ax3, trueTestLoc(1), trueTestLoc(2), 'ko', 'MarkerSize', 10, ...
        'MarkerFaceColor', [0.2 0.6 1], 'LineWidth', 1.5);
    plot(ax3, [trueTestLoc(1) estLoc(1)], [trueTestLoc(2) estLoc(2)], 'r--', 'LineWidth', 1.2);
    legend(ax3, [hAP(1), hTrue, hEst], {'Access Points', 'True Location', 'Estimated Location (1-NN)'}, ...
        'Location', 'best');
    title(ax3, sprintf('True: (%.1f, %.1f) m | Est: (%.1f, %.1f) m | Error: %.2f m', ...
        trueTestLoc(1), trueTestLoc(2), estLoc(1), estLoc(2), locError));
else
    legend(ax3, [hAP(1), hEst], {'Access Points', 'Estimated Customer Location'}, 'Location', 'best');
    title(ax3, sprintf('Fingerprinting Localization -> Estimated Position: (%.1f m, %.1f m)', ...
        estLoc(1), estLoc(2)));
end

xlabel(ax3, 'X (m)'); ylabel(ax3, 'Y (m)');

%% 6. Print Sample Rows of the Unified 2D Fingerprint Table
fingerprintMatrix = [trainLabels, trainFeatures];
apColNames = arrayfun(@(k) sprintf('Pr_AP%d_dBm', k), 1:N, 'UniformOutput', false);
fingerprintTable = array2table(fingerprintMatrix, 'VariableNames', [{'X_m', 'Y_m'}, apColNames]);

fprintf('\n=== Unified Fingerprint Dataset (%d rows x %d columns) ===\n', ...
    size(fingerprintTable, 1), size(fingerprintTable, 2));

% Pick evenly spaced rows from the table so you see varied (X, Y) coordinates
numPreviewRows = 8;
sampleIdx = round(linspace(1, size(fingerprintTable, 1), numPreviewRows));
disp(fingerprintTable(sampleIdx, :));

exportgraphics(tab1, 'figures/training_grid.png', 'Resolution', 300);
exportgraphics(tab2, 'figures/power_contours.png', 'Resolution', 300);
exportgraphics(tab3, 'figures/localization_1nn.png', 'Resolution', 300);
%% --- Helper: Exact Segment-Segment Wall Intersection Counter (m) ---
function m = countWallIntersections(p1, p2, walls)
    % Counts how many wall segments in 'walls' intersect segment p1 -> p2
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