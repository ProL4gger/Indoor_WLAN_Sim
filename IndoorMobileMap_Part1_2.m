clear; clc; close all;

%% 1. Load Saved Floorplan & AP Locations
load('mall_walls.mat', 'walls', 'aps', 'mapWidth', 'mapHeight');
N = size(aps, 1);  % N = 6 APs from ID 1063

%% 2. System Model Parameters (ID: 1063 -> d1=1, d2=0, d3=6, d4=3)
fc  = 2.4e9;              % Carrier frequency: 2.4 GHz
c   = 3e8;                % Speed of light (m/s)
lam = c / fc;             % Wavelength = 0.125 m

n   = 1;                  % Smallest non-zero digit
PAF = 0;                  % Second digit (dB per wall)
Pt  = 10;                 % First two digits (dBm)
Gr  = 3;                  % Fourth digit (dB)
Gt  = 6;                  % Third digit (dB)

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
            d = max(norm(pt - apPos), 0.1);        % Clamp d >= 0.1 m to avoid log(0)
            m = countWallIntersections(pt, apPos, walls);
            L = 10 * log10((4 * pi * d / lam)^n);
            PrMap(r, col, k) = Pt + Gr + Gt - L - m * PAF;
        end
    end
end

% Flatten into training dataset: Features = [AP1* ... AP6*], Labels = [x, y]
trainLabels   = [XGrid(:), YGrid(:)];
trainFeatures = reshape(PrMap, [], N);
fprintf('\n=== Fingerprint Dataset Dimensions ===\n');
fprintf('Spatial Grid (Y x X):       %d x %d (%d reference points)\n', size(XGrid, 1), size(XGrid, 2), size(trainFeatures, 1));
fprintf('3D Power Map (PrMap):       %d x %d x %d (Rows x Cols x APs)\n', size(PrMap, 1), size(PrMap, 2), size(PrMap, 3));
fprintf('Training Features Matrix:   %d x %d (Samples x AP RSSI Features)\n', size(trainFeatures, 1), size(trainFeatures, 2));
fprintf('Training Labels Matrix:     %d x %d (Samples x [X, Y] Coordinates)\n', size(trainLabels, 1), size(trainLabels, 2));

%% 3b. Output: Fingerprinting Training Grid Visualization (Matches PDF Page 3)
figure('Name', 'Fingerprinting Training Grid', 'NumberTitle', 'off');
hold on; axis equal; grid on;
xlim([0 mapWidth]); ylim([0 mapHeight]);

% Plot all training grid points (X-meter spacing)
plot(XGrid(:), YGrid(:), '.', 'Color', [0.2 0.75 0.2], 'MarkerSize', 6);

% Overlay walls and AP markers
plot([walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'b-', 'LineWidth', 1.8);
plot(aps(:,1), aps(:,2), 'ks', 'MarkerSize', 10, 'MarkerFaceColor', 'k');
for k = 1:N
    text(aps(k,1) + 0.8, aps(k,2) + 0.8, sprintf('AP%d', k), ...
        'FontWeight', 'bold', 'Color', 'k', 'BackgroundColor', 'w', 'Margin', 1);
end

xlabel('X (m)'); ylabel('Y (m)');
title(sprintf('Fingerprint Training Database Grid (X = %.1f m, %d Reference Points)', X, numel(XGrid)));
%% 4. Output 1: Contour Plots (Individual APs + All APs Combined)
figure('Name', 'Received Power Contours', 'NumberTitle', 'off', 'Position', [80 80 1250 680]);
for k = 1:N
    subplot(2, 4, k);
    contourf(XGrid, YGrid, PrMap(:, :, k), 12, 'LineColor', 'none'); hold on;
    plot([walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'k-', 'LineWidth', 0.8);
    plot(aps(k,1), aps(k,2), 'rp', 'MarkerSize', 10, 'MarkerFaceColor', 'r');
    colorbar; axis equal tight;
    title(sprintf('AP %d (dBm)', k));
    xlabel('X (m)'); ylabel('Y (m)');
end

% Combined coverage contour (max received power across all APs at each point)
subplot(2, 4, [7 8]);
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
    trueTestLoc = [48.3, 35.4];
    rxInput = zeros(1, N);
    for k = 1:N
        d = max(norm(trueTestLoc - aps(k, :)), 0.1);
        m = countWallIntersections(trueTestLoc, aps(k, :), walls);
        L = 10 * log10((4 * pi * d / lam)^n);
        rxInput(k) = Pt + Gr + Gt - L - m * PAF + 3 * randn();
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
figure('Name', 'Customer Location Estimate (1-NN Fingerprinting)', 'NumberTitle', 'off');
hold on; axis equal; grid on;
xlim([0 mapWidth]); ylim([0 mapHeight]);
plot([walls(:,1) walls(:,3)]', [walls(:,2) walls(:,4)]', 'b-', 'LineWidth', 1.8);

hAP = plot(aps(:,1), aps(:,2), 'ks', 'MarkerSize', 9, 'MarkerFaceColor', [0.1 0.85 0.2]);
for k = 1:N
    text(aps(k,1)+0.8, aps(k,2)+0.8, sprintf('AP%d', k), 'FontWeight', 'bold', 'Color', [0 0.5 0]);
end

hEst = plot(estLoc(1), estLoc(2), 'r*', 'MarkerSize', 14, 'LineWidth', 2);

if ~isempty(trueTestLoc)
    hTrue = plot(trueTestLoc(1), trueTestLoc(2), 'ko', 'MarkerSize', 10, ...
        'MarkerFaceColor', [0.2 0.6 1], 'LineWidth', 1.5);
    plot([trueTestLoc(1) estLoc(1)], [trueTestLoc(2) estLoc(2)], 'r--', 'LineWidth', 1.2);
    legend([hAP(1), hTrue, hEst], {'Access Points', 'True Location', 'Estimated Location (1-NN)'}, ...
        'Location', 'best');
    title(sprintf('True: (%.1f, %.1f) m | Est: (%.1f, %.1f) m | Error: %.2f m', ...
        trueTestLoc(1), trueTestLoc(2), estLoc(1), estLoc(2), locError));
else
    legend([hAP(1), hEst], {'Access Points', 'Estimated Customer Location'}, 'Location', 'best');
    title(sprintf('Fingerprinting Localization -> Estimated Position: (%.1f m, %.1f m)', ...
        estLoc(1), estLoc(2)));
end

xlabel('X (m)'); ylabel('Y (m)');

%% 6. Print Sample Rows of the Unified 2D Fingerprint Table
fingerprintMatrix = [trainLabels, trainFeatures];
apColNames = arrayfun(@(k) sprintf('Pr_AP%d_dBm', k), 1:N, 'UniformOutput', false);
fingerprintTable = array2table(fingerprintMatrix, 'VariableNames', [{'X_m', 'Y_m'}, apColNames]);

fprintf('\n=== Unified Fingerprint Dataset (%d rows x %d columns) ===\n', ...
    size(fingerprintTable, 1), size(fingerprintTable, 2));

% Pick 8 evenly spaced rows from the table so you see varied (X, Y) coordinates
sampleIdx = round(linspace(1, size(fingerprintTable, 1), 8));
disp(fingerprintTable(sampleIdx, :));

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