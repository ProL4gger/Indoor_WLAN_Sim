%% 1. Load image and interactively crop your chosen region
img = imread('Floorplan Snippet.png');
figure('Name', 'Drag rectangle over your floorplan, then double-click inside');
croppedImg = imcrop(img);
close;

%% 2. Set Physical Dimensions & Snapping Parameters
mapWidth     = 90;    % Width in meters (~4.5 m per narrow shop)
mapHeight    = 75;    % Height in meters
gridStep     = 0.5;   % Snap coordinates to 0.5 m grid
cornerTol    = 0.8;   % Snap endpoints to existing corners within 0.8 m
angleStepDeg = 15;    % Snap angles to multiples of 15 deg (covers 0, 30, 45, 60, 90)
                      % Change to 45 if you only want 0, 45, and 90 degrees

%% 3. Launch Interactive Floorplan Editor
fig = figure('Name', 'Mall Floorplan Digitizer', 'NumberTitle', 'off');
ax = axes(fig, 'Position', [0.06 0.11 0.91 0.82]);
image(ax, [0 mapWidth], [mapHeight 0], croppedImg);
set(ax, 'YDir', 'normal');
axis(ax, 'equal', 'tight');
grid(ax, 'on'); hold(ax, 'on');
xticks(ax, 0:5:mapWidth); yticks(ax, 0:5:mapHeight);
xlabel(ax, 'X (meters)'); ylabel(ax, 'Y (meters)');

% Store editor state in figure appdata
state.ax           = ax;
state.walls        = [];
state.history      = {};
state.wallPlots    = gobjects(0);
state.mode         = 'draw';      % 'draw' or 'erase'
state.isDragging   = false;
state.startPt      = [0 0];
state.previewPlot  = plot(ax, nan, nan, 'r--', 'LineWidth', 2);
state.gridStep     = gridStep;
state.cornerTol    = cornerTol;
state.angleStepDeg = angleStepDeg;
state.mapWidth     = mapWidth;
state.mapHeight    = mapHeight;
setappdata(fig, 'state', state);

% Toolbar Buttons (never interrupt mouse callbacks)
uicontrol(fig, 'Style', 'pushbutton', 'String', 'Draw Wall (D)', ...
    'Units', 'normalized', 'Position', [0.06 0.015 0.16 0.05], ...
    'Callback', @(~,~) setMode(fig, 'draw'));
uicontrol(fig, 'Style', 'pushbutton', 'String', 'Erase Doorway (E)', ...
    'Units', 'normalized', 'Position', [0.23 0.015 0.19 0.05], ...
    'Callback', @(~,~) setMode(fig, 'erase'));
uicontrol(fig, 'Style', 'pushbutton', 'String', 'Undo (U)', ...
    'Units', 'normalized', 'Position', [0.43 0.015 0.13 0.05], ...
    'Callback', @(~,~) undoAction(fig));
uicontrol(fig, 'Style', 'pushbutton', 'String', 'Save & Quit (Q)', ...
    'Units', 'normalized', 'Position', [0.57 0.015 0.17 0.05], ...
    'Callback', @(~,~) saveAndClose(fig));

% Attach Mouse & Keyboard Listeners
set(fig, 'WindowButtonDownFcn',   @(src, ~) onMouseDown(src));
set(fig, 'WindowButtonMotionFcn', @(src, ~) onMouseMove(src));
set(fig, 'WindowButtonUpFcn',     @(src, ~) onMouseUp(src));
set(fig, 'WindowKeyPressFcn',     @(src, evt) onKeyPress(src, evt));

updateTitle(fig);

%% --- Mouse & Keyboard Callbacks ---
function onMouseDown(fig)
    if ~strcmp(get(fig, 'SelectionType'), 'normal'), return; end
    state = getappdata(fig, 'state');
    pt = getCursorMeters(state.ax);
    if isempty(pt), return; end

    state.isDragging = true;
    if strcmp(state.mode, 'draw')
        state.startPt = snapPoint(pt, state.walls, state.gridStep, state.cornerTol);
    else
        state.startPt = round(pt / state.gridStep) * state.gridStep;
    end
    setappdata(fig, 'state', state);
end

function onMouseMove(fig)
    state = getappdata(fig, 'state');
    if ~state.isDragging, return; end
    pt = getCursorMeters(state.ax);
    if isempty(pt), return; end

    if strcmp(state.mode, 'draw')
        p2 = computeSnappedEnd(state.startPt, pt, state);
        set(state.previewPlot, 'XData', [state.startPt(1), p2(1)], ...
                               'YData', [state.startPt(2), p2(2)], ...
                               'Color', 'r', 'LineStyle', '--');
    else
        p2 = round(pt / state.gridStep) * state.gridStep;
        x = [state.startPt(1), p2(1), p2(1), state.startPt(1), state.startPt(1)];
        y = [state.startPt(2), state.startPt(2), p2(2), p2(2), state.startPt(2)];
        set(state.previewPlot, 'XData', x, 'YData', y, ...
                               'Color', [0.9 0.2 0.2], 'LineStyle', '-');
    end
end

function onMouseUp(fig)
    state = getappdata(fig, 'state');
    if ~state.isDragging, return; end
    state.isDragging = false;
    set(state.previewPlot, 'XData', nan, 'YData', nan);

    pt = getCursorMeters(state.ax);
    if isempty(pt)
        setappdata(fig, 'state', state);
        return;
    end

    if strcmp(state.mode, 'draw')
        p1 = state.startPt;
        p2 = computeSnappedEnd(p1, pt, state);
        if norm(p2 - p1) >= state.gridStep
            state.history{end+1} = state.walls;
            state.walls = [state.walls; p1, p2];
            setappdata(fig, 'state', state);
            redrawWalls(fig);
        else
            setappdata(fig, 'state', state);
        end
    else
        p1 = state.startPt;
        p2 = round(pt / state.gridStep) * state.gridStep;
        bx1 = min(p1(1), p2(1)); bx2 = max(p1(1), p2(1));
        by1 = min(p1(2), p2(2)); by2 = max(p1(2), p2(2));
        if (bx2 - bx1) > 0 && (by2 - by1) > 0 && ~isempty(state.walls)
            newWalls = clipWallsWithBox(state.walls, bx1, by1, bx2, by2, state.gridStep);
            if ~isequal(state.walls, newWalls)
                state.history{end+1} = state.walls;
                state.walls = newWalls;
                setappdata(fig, 'state', state);
                redrawWalls(fig);
            else
                setappdata(fig, 'state', state);
            end
        else
            setappdata(fig, 'state', state);
        end
    end
    updateTitle(fig);
end

function onKeyPress(fig, evt)
    switch lower(evt.Key)
        case 'd', setMode(fig, 'draw');
        case 'e', setMode(fig, 'erase');
        case 'u', undoAction(fig);
        case 'q', saveAndClose(fig);
    end
end

%% --- Geometry & Snapping Helpers ---
function pt = getCursorMeters(ax)
    cp = get(ax, 'CurrentPoint');
    x = cp(1, 1); y = cp(1, 2);
    xl = xlim(ax); yl = ylim(ax);
    if x < xl(1) || x > xl(2) || y < yl(1) || y > yl(2)
        pt = [];
    else
        pt = [x, y];
    end
end

function p = snapPoint(rawPt, walls, gridStep, cornerTol)
    p = round(rawPt / gridStep) * gridStep;
    if ~isempty(walls)
        pts = [walls(:, 1:2); walls(:, 3:4)];
        [d, idx] = min(vecnorm(pts - p, 2, 2));
        if d <= cornerTol
            p = pts(idx, :);
        end
    end
end

function p2 = computeSnappedEnd(p1, rawEnd, state)
    % 1. Check if cursor is right on an existing corner first (closes angled polygons cleanly)
    if ~isempty(state.walls)
        pts = [state.walls(:, 1:2); state.walls(:, 3:4)];
        [d, idx] = min(vecnorm(pts - rawEnd, 2, 2));
        if d <= state.cornerTol && norm(pts(idx, :) - p1) >= state.gridStep
            p2 = pts(idx, :);
            return;
        end
    end

    % 2. Snap ray angle to nearest multiple of angleStepDeg (0, 15, 30, 45, 60, 75, 90...)
    vec = rawEnd - p1;
    len = norm(vec);
    if len < state.gridStep
        p2 = p1;
        return;
    end
    thetaDeg = atan2d(vec(2), vec(1));
    snappedDeg = round(thetaDeg / state.angleStepDeg) * state.angleStepDeg;

    % Project length onto snapped angle and round endpoint to grid
    rawP2 = p1 + len * [cosd(snappedDeg), sind(snappedDeg)];
    if mod(snappedDeg, 90) == 0
        % Exact horizontal or vertical: keep coordinate locked to p1
        if mod(snappedDeg, 180) == 0
            p2 = [round(rawP2(1) / state.gridStep) * state.gridStep, p1(2)];
        else
            p2 = [p1(1), round(rawP2(2) / state.gridStep) * state.gridStep];
        end
    else
        p2 = round(rawP2 / state.gridStep) * state.gridStep;
    end
end

function newWalls = clipWallsWithBox(walls, bx1, by1, bx2, by2, minLen)
    % Liang-Barsky parametric clipping: cuts doorways out of straight OR diagonal walls
    newWalls = [];
    for i = 1:size(walls, 1)
        p1 = walls(i, 1:2);
        p2 = walls(i, 3:4);
        d = p2 - p1;
        segLen = norm(d);
        if segLen < minLen, continue; end

        p = [-d(1), d(1), -d(2), d(2)];
        q = [p1(1) - bx1, bx2 - p1(1), p1(2) - by1, by2 - p1(2)];

        t0 = 0; t1 = 1;
        intersects = true;
        for k = 1:4
            if p(k) == 0
                if q(k) < 0, intersects = false; break; end
            else
                t = q(k) / p(k);
                if p(k) < 0
                    t0 = max(t0, t);
                else
                    t1 = min(t1, t);
                end
            end
        end

        if ~intersects || t0 >= t1
            newWalls = [newWalls; walls(i, :)]; %#ok<AGROW>
        else
            % Keep portion before the eraser box [0, t0]
            if t0 * segLen >= minLen
                newWalls = [newWalls; p1, p1 + t0 * d]; %#ok<AGROW>
            end
            % Keep portion after the eraser box [t1, 1]
            if (1 - t1) * segLen >= minLen
                newWalls = [newWalls; p1 + t1 * d, p2]; %#ok<AGROW>
            end
        end
    end
end

%% --- UI State Management ---
function setMode(fig, newMode)
    state = getappdata(fig, 'state');
    state.mode = newMode;
    state.isDragging = false;
    set(state.previewPlot, 'XData', nan, 'YData', nan);
    setappdata(fig, 'state', state);
    updateTitle(fig);
end

function undoAction(fig)
    state = getappdata(fig, 'state');
    if ~isempty(state.history)
        state.walls = state.history{end};
        state.history(end) = [];
        setappdata(fig, 'state', state);
        redrawWalls(fig);
        updateTitle(fig);
    end
end

function redrawWalls(fig)
    state = getappdata(fig, 'state');
    delete(state.wallPlots);
    plots = gobjects(size(state.walls, 1), 1);
    for i = 1:size(state.walls, 1)
        plots(i) = plot(state.ax, [state.walls(i,1) state.walls(i,3)], ...
                                  [state.walls(i,2) state.walls(i,4)], ...
                                  'b-', 'LineWidth', 2.2);
    end
    state.wallPlots = plots;
    setappdata(fig, 'state', state);
end

function updateTitle(fig)
    state = getappdata(fig, 'state');
    title(state.ax, sprintf('MODE: %s | Walls: %d | [D] Draw  [E] Erase Doorway  [U] Undo  [Q] Save & Quit', ...
        upper(state.mode), size(state.walls, 1)));
end

function saveAndClose(fig)
    state = getappdata(fig, 'state');
    walls = state.walls;
    mapWidth = state.mapWidth;
    mapHeight = state.mapHeight;
    save('mall_walls.mat', 'walls', 'mapWidth', 'mapHeight');
    fprintf('Saved %d wall segments to mall_walls.mat\n', size(walls, 1));
    delete(fig);
end