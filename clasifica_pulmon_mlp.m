%% CLASIFICACION DE REGION PULMONAR / NO PULMONAR CON UN PERCEPTRON MULTICAPA
% Usa la toolbox de redes neuronales (patternnet).
%
% Datos: datos_pulmon.mat con las variables
%   Xtrain (1048576x3), Ttrain (1048576x1)  -> imagen de 1024x1024
%   Xtest  ( 262144x3), Ttest  ( 262144x1)  -> imagen de  512x512
% Las 3 columnas son los canales R, G, B de cada pixel (reshape por columnas)
% y T es la etiqueta binaria (pulmon / no pulmon).
%
% Al terminar de entrenar aparece un menu para:
%   - subir una imagen de pulmon nueva (y opcionalmente su etiqueta real)
%   - cambiar el numero de neuronas / epocas / tasa y reentrenar

clear; clc; close all;

%% ===================== PARAMETROS CONFIGURABLES =====================
cfg.numNeuronas        = 10;     % neuronas de la capa oculta
cfg.numEpocas          = 1000;   % epocas maximas
cfg.tasaAprendizaje    = 0.3;    % tasa de aprendizaje (learning rate)
cfg.algoritmo          = 'traingdx'; % 'traingdx' (usa la tasa) o 'trainscg' (converge mas rapido)
cfg.balancearClases    = true;   % pondera el error para que no colapse a "todo no pulmon"

cfg.archivoDatos       = 'datos_pulmon.mat';
cfg.maxPatronesEntrena = Inf;    % submuestreo para acelerar (p.ej. 2e5); Inf = todos
cfg.fraccionValidacion = 0.15;   % 0 = sin validacion
cfg.umbral             = 0.5;    % umbral de decision de la salida
cfg.usarGPU            = false;  % true = trainscg en GPU (ignora la tasa)
cfg.semilla            = 1;
cfg.usarDialogo        = true;   % pregunta neuronas/epocas/tasa al iniciar
cfg.verImagenEntrena   = true;   % tambien muestra la ventana de la imagen de entrenamiento
%% =====================================================================

rng(cfg.semilla);
if cfg.usarDialogo, cfg = pedirParametros(cfg); end

%% 1. Carga de datos
S = load(cfg.archivoDatos, 'Xtrain', 'Ttrain', 'Xtest', 'Ttest');
fprintf('Entrenamiento: %d x %d | Prueba: %d x %d\n', size(S.Xtrain), size(S.Xtest));

Xtr = double(S.Xtrain);  Ytr = double(S.Ttrain(:));
Xte = double(S.Xtest);   Yte = double(S.Ttest(:));

% Etiquetas a {0,1}: la clase mayor (p.ej. 1 o 2) se toma como "pulmon"
clases = unique([Ytr; Yte]);
if ~isequal(clases(:)', [0 1])
    fprintf('Etiquetas originales %s -> se mapean a 0/1.\n', mat2str(clases(:)'));
    Ytr = double(Ytr == clases(end));
    Yte = double(Yte == clases(end));
end
fprintf('Proporcion de pulmon -> entrenamiento: %.2f%% | prueba: %.2f%%\n', ...
        100*mean(Ytr), 100*mean(Yte));

%% 2. Entrenamiento y evaluacion
net = entrenaYEvalua(cfg, Xtr, Ytr, Xte, Yte);

%% 3. Menu interactivo
while true
    op = questdlg('Que deseas hacer?', 'Clasificador de pulmon', ...
                  'Subir imagen de pulmon', 'Cambiar neuronas / reentrenar', ...
                  'Salir', 'Subir imagen de pulmon');
    switch op
        case 'Subir imagen de pulmon'
            subirImagen(net, cfg);
        case 'Cambiar neuronas / reentrenar'
            cfg = pedirParametros(cfg);
            net = entrenaYEvalua(cfg, Xtr, Ytr, Xte, Yte);
        otherwise
            break
    end
end

%% ---------------------------- FUNCIONES -----------------------------
function cfg = pedirParametros(cfg)
    a = inputdlg({'Neuronas en la capa oculta', 'Epocas', 'Tasa de aprendizaje'}, ...
                 'Parametros del perceptron multicapa', 1, ...
                 {num2str(cfg.numNeuronas), num2str(cfg.numEpocas), num2str(cfg.tasaAprendizaje)});
    if isempty(a), return; end
    v = str2double(a);
    if ~isnan(v(1)) && v(1) >= 1, cfg.numNeuronas     = round(v(1)); end
    if ~isnan(v(2)) && v(2) >= 1, cfg.numEpocas       = round(v(2)); end
    if ~isnan(v(3)) && v(3) >  0, cfg.tasaAprendizaje = v(3);        end
end

function net = entrenaYEvalua(cfg, Xtr, Ytr, Xte, Yte)
    close all;
    rng(cfg.semilla);

    % Submuestreo opcional (solo para entrenar)
    Xe = Xtr;  Ye = Ytr;
    if size(Xe,1) > cfg.maxPatronesEntrena
        idx = randperm(size(Xe,1), cfg.maxPatronesEntrena);
        Xe = Xe(idx,:);  Ye = Ye(idx);
        fprintf('Entrenando con %d patrones (submuestreo).\n', cfg.maxPatronesEntrena);
    end

    funEntrena = cfg.algoritmo;
    if cfg.usarGPU, funEntrena = 'trainscg'; end
    net = patternnet(cfg.numNeuronas, funEntrena);
    net.layers{1}.transferFcn = 'tansig';
    net.layers{2}.transferFcn = 'logsig';
    net.performFcn = 'crossentropy';
    net.trainParam.epochs = cfg.numEpocas;
    if strcmp(funEntrena, 'traingdx'), net.trainParam.lr = cfg.tasaAprendizaje; end

    if cfg.fraccionValidacion > 0
        net.divideFcn = 'dividerand';
        net.divideParam.trainRatio = 1 - cfg.fraccionValidacion;
        net.divideParam.valRatio   = cfg.fraccionValidacion;
        net.divideParam.testRatio  = 0;
    else
        net.divideFcn = 'dividetrain';
    end

    args = {};
    if cfg.usarGPU, args = {'useGPU', 'yes'}; end
    fprintf('\nEntrenando: %d neuronas, %d epocas, lr = %g ...\n', ...
            cfg.numNeuronas, cfg.numEpocas, cfg.tasaAprendizaje);
    % Pesos de error por clase: sin esto la red suele aprender solo la clase
    % mayoritaria (todo "no pulmon") y la imagen del modelo sale negra
    ew = ones(1, numel(Ye));
    if cfg.balancearClases
        pP = mean(Ye);
        ew(Ye' == 1) = 0.5 / pP;
        ew(Ye' == 0) = 0.5 / (1 - pP);
    end
    [net, tr] = train(net, Xe', Ye', [], [], ew, args{:});
    fprintf('Epocas realizadas: %d\n', tr.num_epochs);
    figure('Name', 'Desempeno de entrenamiento'); plotperform(tr);

    evalua(net, Xte, Yte, 'Prueba', cfg, true);
    if cfg.verImagenEntrena
        evalua(net, Xtr, Ytr, 'Entrenamiento', cfg, false);
    end
end

function evalua(net, X, Y, nombre, cfg, conROC)
    salida = net(X');
    pred   = double(salida(:) >= cfg.umbral);
    fprintf('Salida de la red [%s]: min %.3f, max %.3f\n', nombre, min(salida), max(salida));
    if all(pred == pred(1))
        warning('La red clasifica TODO como una sola clase. Sube epocas/tasa o prueba cfg.algoritmo = ''trainscg''.');
    end

    % Matriz de confusion (filas = real, columnas = predicho; orden [no pulmon, pulmon])
    TN = sum(Y == 0 & pred == 0);  FP = sum(Y == 0 & pred == 1);
    FN = sum(Y == 1 & pred == 0);  TP = sum(Y == 1 & pred == 1);
    C  = [TN FP; FN TP];

    exactitud     = (TP + TN) / numel(Y);
    sensibilidad  = TP / max(TP + FN, 1);
    especificidad = TN / max(TN + FP, 1);
    precision     = TP / max(TP + FP, 1);
    f1            = 2*precision*sensibilidad / max(precision + sensibilidad, eps);

    fprintf('\n===== %s =====\n', nombre);
    fprintf('Matriz de confusion (real x predicho):\n');
    fprintf('                 Pred. No pulmon   Pred. Pulmon\n');
    fprintf('Real No pulmon   %15d %14d\n', C(1,1), C(1,2));
    fprintf('Real Pulmon      %15d %14d\n', C(2,1), C(2,2));
    fprintf('Exactitud     : %.2f %%\n', 100*exactitud);
    fprintf('Sensibilidad  : %.2f %%\n', 100*sensibilidad);
    fprintf('Especificidad : %.2f %%\n', 100*especificidad);
    fprintf('Precision     : %.2f %%\n', 100*precision);
    fprintf('F1            : %.4f\n', f1);

    figure('Name', "Matriz de confusion - " + nombre);
    confusionchart(C, {'No pulmon', 'Pulmon'}, ...
        'Title', sprintf('%s (exactitud %.2f%%)', nombre, 100*exactitud), ...
        'RowSummary', 'row-normalized', 'ColumnSummary', 'column-normalized');

    if conROC
        figure('Name', 'ROC - Prueba'); plotroc(Y', salida(:)');
    end

    % Imagen de la base: reconstruye desde las 3 columnas (R, G, B)
    [r, c] = dimsImagen(size(X,1));
    if ~isempty(r)
        I = columnasAImagen(X, r, c);
        mostrarResultados(I, reshape(pred, r, c), reshape(Y, r, c), ...
            sprintf('%s | neuronas = %d | error = %.2f%%', nombre, ...
            net.layers{1}.size, 100*(1-exactitud)));
    end
end

function subirImagen(net, cfg)
    [f, p] = uigetfile({'*.png;*.jpg;*.jpeg;*.bmp;*.tif;*.tiff;*.mat', ...
        'Imagenes (png, jpg, bmp, tif) o .mat'}, 'Selecciona la imagen de pulmon');
    if isequal(f, 0), return; end
    I = leerArchivo(fullfile(p, f), true);
    if size(I,3) == 1, I = repmat(I, [1 1 3]); end      % gris -> RGB
    I = I(:,:,1:3);
    if isfloat(I) && max(I(:)) <= 1, I = uint8(I*255); end
    [r, c, ~] = size(I);

    X = [reshape(double(I(:,:,1)), r*c, 1), ...
         reshape(double(I(:,:,2)), r*c, 1), ...
         reshape(double(I(:,:,3)), r*c, 1)];
    pred = reshape(double(net(X')' >= cfg.umbral), r, c);

    real = [];
    resp = questdlg('Tienes la etiqueta real (mascara) de esta imagen?', ...
                    'Etiqueta real', 'Si', 'No', 'No');
    if strcmp(resp, 'Si')
        [f2, p2] = uigetfile({'*.png;*.jpg;*.jpeg;*.bmp;*.tif;*.tiff;*.mat', ...
            'Mascara o .mat (p.ej. real_label)'}, 'Selecciona la etiqueta real');
        if ~isequal(f2, 0)
            M = leerArchivo(fullfile(p2, f2), false);
            M = M(:,:,1);
            M = M > min(M(:));                           % pulmon = valor mayor (0/1 o 1/2)
            if ~isequal(size(M), [r c]), M = imresize(M, [r c], 'nearest'); end
            real = double(M);
        end
    end

    if isempty(real)
        mostrarResultados(I, pred, [], sprintf('%s | neuronas = %d', f, net.layers{1}.size));
    else
        err = 100 * mean(pred(:) ~= real(:));
        fprintf('\n%s -> exactitud %.2f%% (error %.2f%%)\n', f, 100-err, err);
        mostrarResultados(I, pred, real, ...
            sprintf('%s | neuronas = %d | error = %.2f%%', f, net.layers{1}.size, err));
    end
end

function mostrarResultados(I, pred, real, titulo)
    figure('Name', titulo, 'NumberTitle', 'off', ...
           'Units', 'normalized', 'Position', [0.05 0.08 0.9 0.82]);
    colormap(gray);
    if isempty(real)
        subplot(1,3,1), imshow(I),         title('Imagen original');
        subplot(1,3,2), imshow(pred, []),  title('Etiquetado del modelo');
        borde = I;
        b = bwperim(pred > 0, 8);
        for k = 1:3, ch = borde(:,:,k); ch(b) = 255*(k==1); borde(:,:,k) = ch; end
        subplot(1,3,3), imshow(borde),     title('Contorno del modelo sobre la imagen');
    else
        FP = pred == 1 & real == 0;       % no pulmon marcado como pulmon
        FN = pred == 0 & real == 1;       % pulmon no detectado
        E  = zeros([size(pred) 3]);
        E(:,:,1) = FP | FN;               % rojo: FP, amarillo: FN
        E(:,:,2) = FN;
        subplot(2,2,1), imshow(I),         title('Imagen original');
        subplot(2,2,2), imshow(pred, []),  title('Etiquetado del modelo');
        subplot(2,2,3), imshow(E), ...
            title(sprintf('Error: %.2f%% (rojo = falso pulmon, amarillo = pulmon perdido)', ...
                  100*mean(pred(:) ~= real(:))));
        subplot(2,2,4), imshow(real, []),  title('Etiquetado real');
    end
    sgtitle(titulo, 'Interpreter', 'none');
end

function A = leerArchivo(ruta, prefiereRGB)
    [~, ~, ext] = fileparts(ruta);
    if strcmpi(ext, '.mat')
        S = load(ruta);
        campos = fieldnames(S);
        elegido = campos{1};
        for k = 1:numel(campos)
            v = S.(campos{k});
            if isnumeric(v) || islogical(v)
                if prefiereRGB && ndims(v) == 3, elegido = campos{k}; break; end
                if ~prefiereRGB && ismatrix(v),  elegido = campos{k}; break; end
            end
        end
        A = S.(elegido);
    else
        A = imread(ruta);
    end
end

function [r, c] = dimsImagen(n)
    r = round(sqrt(n)); c = r;
    if r*c ~= n, r = []; c = []; end
end

function I = columnasAImagen(X, r, c)
    I = uint8(cat(3, reshape(X(:,1), r, c), reshape(X(:,2), r, c), reshape(X(:,3), r, c)));
end
